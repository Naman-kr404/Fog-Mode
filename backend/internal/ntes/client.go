package ntes

import (
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/http/cookiejar"
	"net/url"
	"strings"
	"time"
)

const baseURL = "https://enquiry.indianrail.gov.in/mntes/"

// Client fetches live train schedules, platforms, and delays from Indian Railways NTES.
type Client struct {
	timeout time.Duration
}

// NewClient creates an NTES Client.
func NewClient() *Client {
	return &Client{
		timeout: 15 * time.Second,
	}
}

// FetchTrainRunning queries NTES for a train number and start date (YYYY-MM-DD),
// returning parsed stops, arrival/departure times, delays, and platform badges.
func (c *Client) FetchTrainRunning(ctx context.Context, trainNo, startDateISO string) (TrainRunningDetails, error) {
	trainNo = strings.TrimSpace(trainNo)
	if len(trainNo) < 4 {
		return TrainRunningDetails{}, fmt.Errorf("invalid train number %q", trainNo)
	}
	parsedDate, err := time.Parse("2006-01-02", strings.TrimSpace(startDateISO))
	if err != nil {
		return TrainRunningDetails{}, fmt.Errorf("invalid date %q (expected YYYY-MM-DD)", startDateISO)
	}
	ntesDate := parsedDate.Format("02-Jan-2006")

	jar, err := cookiejar.New(nil)
	if err != nil {
		return TrainRunningDetails{}, err
	}
	httpClient := &http.Client{
		Jar:     jar,
		Timeout: c.timeout,
	}

	// 1. Establish NTES session cookie.
	if err := c.bootstrapSession(ctx, httpClient); err != nil {
		return TrainRunningDetails{}, fmt.Errorf("NTES session init failed: %w", err)
	}

	// 2. Fetch dynamic CSRF token pair [name, value].
	tokenName, tokenVal, err := c.fetchCSRFToken(ctx, httpClient)
	if err != nil {
		return TrainRunningDetails{}, fmt.Errorf("NTES token fetch failed: %w", err)
	}

	// 3. POST to TrainRunning&subOpt=fullR for full stop list + platforms + live delays.
	endpoint := fmt.Sprintf("%str?opt=TrainRunning&subOpt=fullR&trainNo=%s&jDate=%s",
		baseURL, url.QueryEscape(trainNo), url.QueryEscape(ntesDate))

	form := url.Values{}
	form.Set("lan", "en")
	form.Set(tokenName, tokenVal)

	req, err := http.NewRequestWithContext(ctx, http.MethodPost, endpoint, strings.NewReader(form.Encode()))
	if err != nil {
		return TrainRunningDetails{}, err
	}
	req.Header.Set("Content-Type", "application/x-www-form-urlencoded")
	req.Header.Set("User-Agent", "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36")
	req.Header.Set("Referer", baseURL)

	resp, err := httpClient.Do(req)
	if err != nil {
		return TrainRunningDetails{}, fmt.Errorf("NTES request failed: %w", err)
	}
	defer resp.Body.Close()

	if resp.StatusCode != http.StatusOK {
		return TrainRunningDetails{}, fmt.Errorf("NTES returned HTTP %d", resp.StatusCode)
	}

	bodyBytes, err := io.ReadAll(io.LimitReader(resp.Body, 4*1024*1024))
	if err != nil {
		return TrainRunningDetails{}, err
	}

	return ParseFullRunningHTML(string(bodyBytes), trainNo, startDateISO)
}

func (c *Client) bootstrapSession(ctx context.Context, httpClient *http.Client) error {
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, baseURL, nil)
	if err != nil {
		return err
	}
	req.Header.Set("User-Agent", "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36")
	resp, err := httpClient.Do(req)
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	_, _ = io.Copy(io.Discard, resp.Body)
	if resp.StatusCode != http.StatusOK {
		return fmt.Errorf("HTTP %d", resp.StatusCode)
	}
	return nil
}

func (c *Client) fetchCSRFToken(ctx context.Context, httpClient *http.Client) (string, string, error) {
	endpoint := fmt.Sprintf("%sGetCSRFToken?t=%d", baseURL, time.Now().UnixMilli())
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, endpoint, nil)
	if err != nil {
		return "", "", err
	}
	req.Header.Set("User-Agent", "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36")
	req.Header.Set("Referer", baseURL)

	resp, err := httpClient.Do(req)
	if err != nil {
		return "", "", err
	}
	defer resp.Body.Close()

	var pair []string
	if err := json.NewDecoder(resp.Body).Decode(&pair); err != nil {
		return "", "", err
	}
	if len(pair) < 2 {
		return "", "", fmt.Errorf("unexpected CSRF token payload")
	}
	return pair[0], pair[1], nil
}
