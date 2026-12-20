package ntes

import (
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/http/cookiejar"
	"net/url"
	"regexp"
	"strings"
	"sync"
	"time"

	"github.com/PuerkitoBio/goquery"
)

// BetweenStationTrain represents a single service returned by NTES Trains Between Stations.
type BetweenStationTrain struct {
	TrainNumber   string `json:"train_number"`
	TrainName     string `json:"train_name"`
	TrainType     string `json:"train_type"`
	DaysOfRun     string `json:"days_of_run"`
	ScheduleInfo  string `json:"schedule_info"`
	OriginCode    string `json:"origin_code"`
	OriginName    string `json:"origin_name"`
	DepartureTime string `json:"departure_time"` // HH:MM
	DestCode      string `json:"destination_code"`
	DestName      string `json:"destination_name"`
	ArrivalTime   string `json:"arrival_time"` // HH:MM
	Duration      string `json:"duration"`
	Classes       string `json:"classes"`
}

var (
	trainNumPrefixRe = regexp.MustCompile(`^(\d{4,5})\s*(.*)$`)
	hhmmRe           = regexp.MustCompile(`\b(\d{1,2}:\d{2})\b`)
	stationDataCache struct {
		mu        sync.RWMutex
		byCode    map[string]string // CODE -> "CODE - NAME"
		fetchedAt time.Time
	}
)

type rawStationEntry struct {
	Code string `json:"code"`
	Name string `json:"name"`
}

// FetchTrainsBetweenStations queries NTES Trains Between Stations for two station codes.
func (c *Client) FetchTrainsBetweenStations(ctx context.Context, fromCode, toCode string) ([]BetweenStationTrain, error) {
	fromClean := strings.ToUpper(strings.TrimSpace(fromCode))
	toClean := strings.ToUpper(strings.TrimSpace(toCode))
	if fromClean == "" || toClean == "" {
		return nil, fmt.Errorf("from and to station codes are required")
	}

	jar, err := cookiejar.New(nil)
	if err != nil {
		return nil, err
	}
	httpClient := &http.Client{
		Jar:     jar,
		Timeout: c.timeout,
	}

	if err := c.bootstrapSession(ctx, httpClient); err != nil {
		return nil, fmt.Errorf("NTES session init failed: %w", err)
	}

	fromInput, err := c.resolveStationInput(ctx, httpClient, fromClean)
	if err != nil {
		return nil, err
	}
	toInput, err := c.resolveStationInput(ctx, httpClient, toClean)
	if err != nil {
		return nil, err
	}

	tokenName, tokenVal, err := c.fetchCSRFToken(ctx, httpClient)
	if err != nil {
		return nil, fmt.Errorf("NTES token fetch failed: %w", err)
	}

	form := url.Values{}
	form.Set("lan", "en")
	form.Set("jFromStationInput", fromInput)
	form.Set("jToStationInput", toInput)
	form.Set(tokenName, tokenVal)

	endpoint := baseURL + "q?opt=TrainsBetweenStation&subOpt=tbs"
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, endpoint, strings.NewReader(form.Encode()))
	if err != nil {
		return nil, err
	}
	req.Header.Set("Content-Type", "application/x-www-form-urlencoded")
	req.Header.Set("User-Agent", "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36")
	req.Header.Set("Referer", baseURL)

	resp, err := httpClient.Do(req)
	if err != nil {
		return nil, fmt.Errorf("NTES trains-between-stations request failed: %w", err)
	}
	defer resp.Body.Close()

	if resp.StatusCode != http.StatusOK {
		return nil, fmt.Errorf("NTES returned HTTP %d", resp.StatusCode)
	}

	bodyBytes, err := io.ReadAll(io.LimitReader(resp.Body, 4*1024*1024))
	if err != nil {
		return nil, err
	}

	return ParseTrainsBetweenStationsHTML(string(bodyBytes), fromClean, toClean)
}

// ParseTrainsBetweenStationsHTML parses `tr.train-row` entries from NTES Trains Between Stations HTML.
func ParseTrainsBetweenStationsHTML(htmlContent, fromCode, toCode string) ([]BetweenStationTrain, error) {
	if strings.TrimSpace(htmlContent) == "" {
		return nil, fmt.Errorf("empty NTES trains-between-stations response")
	}

	doc, err := goquery.NewDocumentFromReader(strings.NewReader(htmlContent))
	if err != nil {
		return nil, fmt.Errorf("failed to parse NTES TBS HTML: %w", err)
	}

	var trains []BetweenStationTrain
	doc.Find("tr.train-row").Each(func(_ int, row *goquery.Selection) {
		td := row.Find("td").First()
		if td.Length() == 0 {
			return
		}

		daysAttr, _ := row.Attr("data-days")
		typeAttr, _ := row.Attr("data-train-type")

		// Direct span children: span[0] = "12640  BRINDAVAN SF EXP", span[1] = "Daily | Superfast"
		topSpans := td.ChildrenFiltered("span")
		titleLine := cleanSpaces(topSpans.Eq(0).Text())
		schedLine := cleanSpaces(topSpans.Eq(1).Text())

		trainNo, trainName := parseTrainTitle(titleLine)
		if trainNo == "" {
			return
		}

		// Flex div contains left span (origin + dep time), middle div (duration + classes), right span (dest + arr time).
		flexDiv := td.ChildrenFiltered("div").Last()
		leftSpan := flexDiv.ChildrenFiltered("span").Eq(0)
		midDiv := flexDiv.ChildrenFiltered("div").First()
		rightSpan := flexDiv.ChildrenFiltered("span").Eq(1)

		depTime := extractFirstTime(leftSpan)
		arrTime := extractFirstTime(rightSpan)
		originName, parsedOriginCode := extractStationCell(leftSpan, fromCode)
		destName, parsedDestCode := extractStationCell(rightSpan, toCode)
		duration, classes := parseMidCell(midDiv)

		trains = append(trains, BetweenStationTrain{
			TrainNumber:   trainNo,
			TrainName:     trainName,
			TrainType:     strings.TrimSpace(typeAttr),
			DaysOfRun:     strings.TrimSpace(daysAttr),
			ScheduleInfo:  schedLine,
			OriginCode:    parsedOriginCode,
			OriginName:    originName,
			DepartureTime: depTime,
			DestCode:      parsedDestCode,
			DestName:      destName,
			ArrivalTime:   arrTime,
			Duration:      duration,
			Classes:       classes,
		})
	})

	return trains, nil
}

func (c *Client) resolveStationInput(ctx context.Context, httpClient *http.Client, code string) (string, error) {
	stationDataCache.mu.RLock()
	if stationDataCache.byCode != nil && time.Since(stationDataCache.fetchedAt) < 12*time.Hour {
		if formatted, ok := stationDataCache.byCode[code]; ok {
			stationDataCache.mu.RUnlock()
			return formatted, nil
		}
		stationDataCache.mu.RUnlock()
		return code, nil
	}
	stationDataCache.mu.RUnlock()

	req, err := http.NewRequestWithContext(ctx, http.MethodGet, baseURL+"javascripts/station_data.js", nil)
	if err != nil {
		return code, nil
	}
	req.Header.Set("User-Agent", "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36")
	req.Header.Set("Referer", baseURL)

	resp, err := httpClient.Do(req)
	if err != nil {
		return code, nil
	}
	defer resp.Body.Close()

	rawBytes, err := io.ReadAll(io.LimitReader(resp.Body, 4*1024*1024))
	if err != nil {
		return code, nil
	}
	raw := string(rawBytes)
	start := strings.Index(raw, "[")
	end := strings.LastIndex(raw, "]")
	if start == -1 || end <= start {
		return code, nil
	}

	var entries []rawStationEntry
	if err := json.Unmarshal([]byte(raw[start:end+1]), &entries); err != nil {
		return code, nil
	}

	mapped := make(map[string]string, len(entries))
	for _, e := range entries {
		cUp := strings.ToUpper(strings.TrimSpace(e.Code))
		nUp := strings.ToUpper(strings.TrimSpace(e.Name))
		if cUp != "" && nUp != "" {
			mapped[cUp] = fmt.Sprintf("%s - %s", cUp, nUp)
		}
	}

	stationDataCache.mu.Lock()
	stationDataCache.byCode = mapped
	stationDataCache.fetchedAt = time.Now()
	stationDataCache.mu.Unlock()

	if formatted, ok := mapped[code]; ok {
		return formatted, nil
	}
	return code, nil
}

func parseTrainTitle(line string) (string, string) {
	m := trainNumPrefixRe.FindStringSubmatch(strings.TrimSpace(line))
	if len(m) != 3 {
		return "", ""
	}
	return strings.TrimSpace(m[1]), strings.TrimSpace(m[2])
}

func extractFirstTime(sel *goquery.Selection) string {
	bText := cleanSpaces(sel.Find("b").First().Text())
	if m := hhmmRe.FindStringSubmatch(bText); len(m) == 2 {
		return m[1]
	}
	full := cleanSpaces(sel.Text())
	if m := hhmmRe.FindStringSubmatch(full); len(m) == 2 {
		return m[1]
	}
	return ""
}

func extractStationCell(sel *goquery.Selection, fallbackCode string) (string, string) {
	htmlStr, err := sel.Html()
	if err != nil {
		return "", fallbackCode
	}
	parts := strings.Split(htmlStr, "<br")
	var name, code string
	if len(parts) >= 2 {
		name = cleanTagText(parts[1])
	}
	if len(parts) >= 3 {
		code = strings.ToUpper(cleanTagText(parts[2]))
	}
	if code == "" {
		code = fallbackCode
	}
	return name, code
}

func cleanTagText(fragment string) string {
	// Split on "<br" leaves either ">..." or "/>..." at the start of subsequent chunks.
	trimmed := strings.TrimSpace(fragment)
	if strings.HasPrefix(trimmed, "/>") {
		fragment = trimmed[2:]
	} else if strings.HasPrefix(trimmed, ">") {
		fragment = trimmed[1:]
	}
	doc, err := goquery.NewDocumentFromReader(strings.NewReader("<div>" + fragment + "</div>"))
	if err != nil {
		return cleanSpaces(fragment)
	}
	return cleanSpaces(doc.Text())
}

func parseMidCell(sel *goquery.Selection) (string, string) {
	htmlStr, err := sel.Html()
	if err != nil {
		return "", ""
	}
	parts := strings.Split(htmlStr, "<br")
	duration := ""
	classes := ""
	if len(parts) >= 1 {
		duration = strings.Trim(cleanTagText(parts[0]), "- ")
	}
	if len(parts) >= 2 {
		classes = cleanTagText(parts[1])
	}
	return duration, classes
}
