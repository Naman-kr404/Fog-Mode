package ntes

import (
	"fmt"
	"regexp"
	"strconv"
	"strings"
	"time"

	"github.com/PuerkitoBio/goquery"
)

// StopInfo represents a single station row parsed from NTES full running HTML.
type StopInfo struct {
	StationName          string     `json:"station_name"`
	StationCode          string     `json:"station_code"`
	Platform             string     `json:"platform"`
	PlatformTentative    bool       `json:"platform_tentative"`
	DistanceKM           int        `json:"distance_km"`
	Type                 string     `json:"type"` // "Stop" or "Non-stop"
	IsCurrentStation     bool       `json:"is_current_station"`
	ScheduledArrival     *time.Time `json:"scheduled_arrival,omitempty"`
	ExpectedArrival      *time.Time `json:"expected_arrival,omitempty"`
	ScheduledArrivalText string     `json:"scheduled_arrival_text"`
	ExpectedArrivalText  string     `json:"expected_arrival_text"`
	ArrivalDelayMin      int        `json:"arrival_delay_minutes"`
	ArrivalStatus        string     `json:"arrival_status"`
	ScheduledDeparture   *time.Time `json:"scheduled_departure,omitempty"`
	ExpectedDeparture    *time.Time `json:"expected_departure,omitempty"`
	ScheduledDepText     string     `json:"scheduled_departure_text"`
	ExpectedDepText      string     `json:"expected_departure_text"`
	DepartureDelayMin    int        `json:"departure_delay_minutes"`
	DepartureStatus      string     `json:"departure_status"`
	IsExpected           bool       `json:"is_expected"`
}

// TrainRunningDetails contains the parsed train schedule, live status, and stops from NTES.
type TrainRunningDetails struct {
	TrainNumber      string     `json:"train_number"`
	TrainName        string     `json:"train_name"`
	StartDate        string     `json:"start_date"` // YYYY-MM-DD
	NTESDate         string     `json:"ntes_date"`  // DD-MMM-YYYY
	LiveStatusBanner string     `json:"live_status_banner"`
	CurrentStation   string     `json:"current_station"`
	Stops            []StopInfo `json:"stops"`
	FetchedAt        time.Time  `json:"fetched_at"`
}

var (
	istLocation   = time.FixedZone("IST", 5*3600+30*60)
	timeDateRe    = regexp.MustCompile(`(\d{1,2}:\d{2})\s+(\d{1,2}-[A-Za-z]{3})`)
	pfStripRe     = regexp.MustCompile(`(?i)\bPF\b`)
	codeTokenRe   = regexp.MustCompile(`^[A-Z0-9]{1,6}$`)
	delayHoursRe  = regexp.MustCompile(`(?i)(\d+)\s*Hr`)
	delayMinsRe   = regexp.MustCompile(`(?i)(\d+)\s*Min`)
)

// ParseFullRunningHTML parses NTES `tr?opt=TrainRunning&subOpt=fullR` HTML
// using the same .stopRow / .nonStopRow, div.w3-container, and .w3-orange rules.
func ParseFullRunningHTML(htmlContent, trainNo, startDateISO string) (TrainRunningDetails, error) {
	if strings.TrimSpace(htmlContent) == "" {
		return TrainRunningDetails{}, fmt.Errorf("empty NTES response for train %s on %s", trainNo, startDateISO)
	}

	doc, err := goquery.NewDocumentFromReader(strings.NewReader(htmlContent))
	if err != nil {
		return TrainRunningDetails{}, fmt.Errorf("failed to parse NTES HTML: %w", err)
	}

	baseDate, err := time.ParseInLocation("2006-01-02", startDateISO, istLocation)
	if err != nil {
		baseDate = time.Now().In(istLocation)
	}

	details := TrainRunningDetails{
		TrainNumber: strings.TrimSpace(trainNo),
		StartDate:   startDateISO,
		NTESDate:    baseDate.Format("02-Jan-2006"),
		FetchedAt:   time.Now().UTC(),
	}

	// Parse header title & live status banner.
	header := doc.Find("header").First()
	if header.Length() > 0 {
		titleBold := strings.TrimSpace(header.Find("b").First().Text())
		if strings.Contains(titleBold, "-") {
			parts := strings.SplitN(titleBold, "-", 2)
			if details.TrainNumber == "" {
				details.TrainNumber = strings.TrimSpace(parts[0])
			}
			details.TrainName = strings.TrimSpace(parts[1])
		} else if titleBold != "" {
			details.TrainName = titleBold
		}
		banner := strings.TrimSpace(header.Find("div.panel b").First().Text())
		details.LiveStatusBanner = cleanSpaces(banner)
	}
	if details.TrainName == "" {
		pageTitle := strings.TrimSpace(doc.Find("title").First().Text())
		if strings.Contains(pageTitle, "-") {
			parts := strings.SplitN(pageTitle, "-", 2)
			details.TrainName = strings.TrimSpace(parts[1])
		}
	}

	doc.Find(".stopRow, .nonStopRow").Each(func(_ int, row *goquery.Selection) {
		isStop := row.HasClass("stopRow")
		isCurrent := row.HasClass("currentStation")

		if !isStop && !isCurrent {
			// Skip hidden non-stopping intermediate stations unless they mark current train position.
			return
		}

		stop := StopInfo{
			Type:             "Stop",
			IsCurrentStation: isCurrent,
		}
		if !isStop {
			stop.Type = "Non-stop"
		}

		// Mirror the Python reference: inspect div.w3-container blocks inside each row.
		containers := row.Find("div.w3-container")
		if containers.Length() == 0 {
			return
		}

		// First w3-container is the Arrival column.
		arrContainer := containers.First()
		arrTimes, arrExpectedFlag, arrStatus := extractTimePair(arrContainer, baseDate)
		stop.ScheduledArrivalText = arrTimes.schedText
		stop.ExpectedArrivalText = arrTimes.expText
		stop.ScheduledArrival = arrTimes.schedTime
		stop.ExpectedArrival = arrTimes.expTime
		stop.ArrivalStatus = arrStatus
		stop.IsExpected = stop.IsExpected || arrExpectedFlag
		if arrTimes.schedTime != nil && arrTimes.expTime != nil {
			stop.ArrivalDelayMin = int(arrTimes.expTime.Sub(*arrTimes.schedTime).Minutes())
		} else if arrStatus != "" {
			stop.ArrivalDelayMin = parseDelayBadgeMinutes(arrStatus)
		}

		// Extract station name, station code, platform (.w3-orange), and distance from containers.
		containers.Each(func(idx int, c *goquery.Selection) {
			if idx == 0 {
				return
			}
			// Platform badge (.w3-orange)
			if stop.Platform == "" {
				badge := c.Find(".w3-orange").First()
				if badge.Length() > 0 {
					rawPF := cleanSpaces(badge.Text())
					stop.PlatformTentative = strings.Contains(rawPF, "*")
					cleanedPF := strings.TrimSpace(strings.ReplaceAll(pfStripRe.ReplaceAllString(rawPF, ""), "*", ""))
					stop.Platform = cleanedPF
				}
			}

			// Bold tags inside station container for station name, code, and distance.
			c.Find("b").Each(func(_ int, b *goquery.Selection) {
				txt := cleanSpaces(b.Text())
				if txt == "" || strings.Contains(txt, ":") {
					return
				}
				if stop.DistanceKM == 0 {
					if km, ok := parseIntOnly(txt); ok {
						// Check parent text mentions KMs
						if strings.Contains(strings.ToUpper(b.Parent().Text()), "KM") {
							stop.DistanceKM = km
							return
						}
					}
				}
				// Station code + optional PF badge inside same <b>
				if b.Find(".w3-orange").Length() > 0 {
					clone := b.Clone()
					clone.Find(".w3-orange").Remove()
					code := cleanSpaces(clone.Text())
					if code != "" && stop.StationCode == "" {
						stop.StationCode = strings.ToUpper(code)
					}
					return
				}
				// Station name: first bold text without digits and length > 2 (excluding SRC/DST)
				if stop.StationName == "" && len(txt) > 2 && !hasDigit(txt) && txt != "SRC" && txt != "DST" && !strings.EqualFold(txt, "Non-Stopping") {
					stop.StationName = txt
					return
				}
				if stop.StationCode == "" && len(txt) <= 6 && codeTokenRe.MatchString(txt) && txt != "SRC" && txt != "DST" {
					stop.StationCode = txt
				}
			})
		})

		// Last w3-container with text-align:right (or last container overall if >= 3) is Departure.
		if containers.Length() >= 3 {
			depContainer := containers.Last()
			depTimes, depExpectedFlag, depStatus := extractTimePair(depContainer, baseDate)
			stop.ScheduledDepText = depTimes.schedText
			stop.ExpectedDepText = depTimes.expText
			stop.ScheduledDeparture = depTimes.schedTime
			stop.ExpectedDeparture = depTimes.expTime
			stop.DepartureStatus = depStatus
			stop.IsExpected = stop.IsExpected || depExpectedFlag
			if depTimes.schedTime != nil && depTimes.expTime != nil {
				stop.DepartureDelayMin = int(depTimes.expTime.Sub(*depTimes.schedTime).Minutes())
			} else if depStatus != "" {
				stop.DepartureDelayMin = parseDelayBadgeMinutes(depStatus)
			}
		}

		if isCurrent && stop.StationName != "" {
			if stop.StationCode != "" {
				details.CurrentStation = fmt.Sprintf("%s (%s)", stop.StationName, stop.StationCode)
			} else {
				details.CurrentStation = stop.StationName
			}
		}

		if stop.StationName != "" || stop.StationCode != "" {
			details.Stops = append(details.Stops, stop)
		}
	})

	if len(details.Stops) == 0 {
		return TrainRunningDetails{}, fmt.Errorf("no stops found on NTES for train %s on %s (train may not run on this date)", trainNo, details.NTESDate)
	}

	return details, nil
}

type parsedTimePair struct {
	schedText string
	expText   string
	schedTime *time.Time
	expTime   *time.Time
}

func extractTimePair(container *goquery.Selection, baseDate time.Time) (parsedTimePair, bool, string) {
	var rawTimes []string
	var isExpected bool

	container.Find("b").Each(func(_ int, b *goquery.Selection) {
		txt := cleanSpaces(b.Text())
		if strings.Contains(txt, ":") {
			if strings.Contains(txt, "*") {
				isExpected = true
			}
			rawTimes = append(rawTimes, txt)
		}
	})

	status := cleanSpaces(container.Find("span.w3-round").First().Text())

	var res parsedTimePair
	if len(rawTimes) > 0 {
		res.schedText = rawTimes[0]
		res.schedTime = parseNTESDateTime(rawTimes[0], baseDate)
	}
	if len(rawTimes) > 1 {
		res.expText = rawTimes[1]
		res.expTime = parseNTESDateTime(rawTimes[1], baseDate)
	} else if len(rawTimes) == 1 {
		res.expText = rawTimes[0]
		res.expTime = res.schedTime
	}
	return res, isExpected, status
}

func parseNTESDateTime(raw string, baseDate time.Time) *time.Time {
	cleaned := strings.ReplaceAll(raw, "*", "")
	m := timeDateRe.FindStringSubmatch(cleaned)
	if len(m) != 3 {
		return nil
	}
	hhmm := m[1]
	ddMon := m[2]

	// Try current year, next year (Dec -> Jan wrap), or previous year.
	for _, yearOffset := range []int{0, 1, -1} {
		year := baseDate.Year() + yearOffset
		candidateStr := fmt.Sprintf("%s-%d %s", ddMon, year, hhmm)
		parsed, err := time.ParseInLocation("2-Jan-2006 15:04", candidateStr, istLocation)
		if err != nil {
			continue
		}
		diff := parsed.Sub(baseDate)
		if diff >= -48*time.Hour && diff <= 14*24*time.Hour {
			utc := parsed.UTC()
			return &utc
		}
	}
	return nil
}

func cleanSpaces(s string) string {
	return strings.Join(strings.Fields(strings.ReplaceAll(s, "\u00a0", " ")), " ")
}

func hasDigit(s string) bool {
	for _, r := range s {
		if r >= '0' && r <= '9' {
			return true
		}
	}
	return false
}

func parseIntOnly(s string) (int, bool) {
	v, err := strconv.Atoi(strings.TrimSpace(s))
	return v, err == nil
}

func parseDelayBadgeMinutes(status string) int {
	upper := strings.ToUpper(status)
	if strings.Contains(upper, "ON TIME") || strings.Contains(upper, "RIGHT TIME") {
		return 0
	}
	total := 0
	if m := delayHoursRe.FindStringSubmatch(status); len(m) == 2 {
		if h, err := strconv.Atoi(m[1]); err == nil {
			total += h * 60
		}
	}
	if m := delayMinsRe.FindStringSubmatch(status); len(m) == 2 {
		if mins, err := strconv.Atoi(m[1]); err == nil {
			total += mins
		}
	}
	return total
}
