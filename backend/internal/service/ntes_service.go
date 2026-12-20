package service

import (
	"context"
	"fmt"
	"math"
	"sort"
	"strings"
	"sync"
	"time"

	"fogmode/internal/domain"
	"fogmode/internal/ntes"
)

// CommonInterchange describes a station where Train 1 arrives and Train 2 departs.
type CommonInterchange struct {
	StationCode           string     `json:"station_code"`
	StationName           string     `json:"station_name"`
	Train1Arrival         *time.Time `json:"train1_arrival,omitempty"`
	Train1ExpectedArrival *time.Time `json:"train1_expected_arrival,omitempty"`
	Train1DelayMin        int        `json:"train1_delay_minutes"`
	Train1Platform        string     `json:"train1_platform"`
	Train2Departure       *time.Time `json:"train2_departure,omitempty"`
	Train2Platform        string     `json:"train2_platform"`
	ConnectionGapMin      *int       `json:"connection_gap_minutes,omitempty"`
}

// AlternateTrainOption represents a real NTES train departing after Train 1 arrives.
type AlternateTrainOption struct {
	TrainNumber         string    `json:"train_number"`
	TrainName           string    `json:"train_name"`
	ScheduleInfo        string    `json:"schedule_info"`
	DaysOfRun           string    `json:"days_of_run"`
	OriginCode          string    `json:"origin_code"`
	DestinationCode     string    `json:"destination_code"`
	DepartureTimestamp  time.Time `json:"departure_timestamp"`
	DepartureTimeText   string    `json:"departure_time_text"`
	ArrivalTimeText     string    `json:"arrival_time_text"`
	Duration            string    `json:"duration"`
	Classes             string    `json:"classes"`
	MinutesAfterArrival int       `json:"minutes_after_arrival"`
	CanMakeTransfer     bool      `json:"can_make_transfer"`
	IsNextDay           bool      `json:"is_next_day"`
}

// AlternateTrainsResponse bundles NTES alternate trains ordered earliest-first after Train 1 arrives.
type AlternateTrainsResponse struct {
	OriginCode            string                 `json:"origin_code"`
	DestinationCode       string                 `json:"destination_code"`
	FirstTrainExpectedArr time.Time              `json:"first_train_expected_arrival"`
	RequiredTransferMin   float64                `json:"required_transfer_minutes"`
	Trains                []AlternateTrainOption `json:"trains"`
	FetchedAt             time.Time              `json:"fetched_at"`
}

// ConnectionLookupResult bundles both trains' NTES details and matching interchange stations.
type ConnectionLookupResult struct {
	Train1               ntes.TrainRunningDetails `json:"train1"`
	Train2               ntes.TrainRunningDetails `json:"train2"`
	CommonStations       []CommonInterchange      `json:"common_stations"`
	SuggestedInterchange string                   `json:"suggested_interchange"`
}

// NTESService handles fetching and matching train details from Indian Railways NTES.
type NTESService struct {
	client *ntes.Client
}

// NewNTESService creates an NTESService.
func NewNTESService(client *ntes.Client) *NTESService {
	return &NTESService{client: client}
}

func (s *NTESService) LookupTrain(ctx context.Context, trainNo, dateISO string) (ntes.TrainRunningDetails, error) {
	return s.client.FetchTrainRunning(ctx, trainNo, dateISO)
}

func (s *NTESService) LookupConnection(ctx context.Context, train1No, train1Date, train2No, train2Date string) (ConnectionLookupResult, error) {
	var (
		t1, t2     ntes.TrainRunningDetails
		err1, err2 error
		wg         sync.WaitGroup
	)

	wg.Add(2)
	go func() {
		defer wg.Done()
		t1, err1 = s.client.FetchTrainRunning(ctx, train1No, train1Date)
	}()
	go func() {
		defer wg.Done()
		t2, err2 = s.client.FetchTrainRunning(ctx, train2No, train2Date)
	}()
	wg.Wait()

	if err1 != nil {
		return ConnectionLookupResult{}, fmt.Errorf("Train 1 (%s): %w", train1No, err1)
	}
	if err2 != nil {
		return ConnectionLookupResult{}, fmt.Errorf("Train 2 (%s): %w", train2No, err2)
	}

	common := findCommonInterchanges(t1, t2)
	suggested := pickBestInterchange(common)

	return ConnectionLookupResult{
		Train1:               t1,
		Train2:               t2,
		CommonStations:       common,
		SuggestedInterchange: suggested,
	}, nil
}

// RefreshJourneyFromNTES fetches fresh live status for Train 1 (and Train 2 platform if available)
// and records an updated observation into JourneyService.
func (s *NTESService) RefreshJourneyFromNTES(ctx context.Context, journeys *JourneyService, journeyID string) (domain.JourneySnapshot, error) {
	snap, err := journeys.GetSnapshot(ctx, journeyID)
	if err != nil {
		return domain.JourneySnapshot{}, err
	}
	j := snap.Journey
	if len(j.Legs) < 2 {
		return domain.JourneySnapshot{}, fmt.Errorf("journey has fewer than 2 legs")
	}

	leg1 := j.Legs[0]
	leg2 := j.Legs[1]
	date1 := leg1.JourneyDate
	if date1 == "" {
		date1 = leg1.ScheduledDeparture.In(time.FixedZone("IST", 5*3600+30*60)).Format("2006-01-02")
	}

	t1, err := s.client.FetchTrainRunning(ctx, leg1.TrainNumber, date1)
	if err != nil {
		return domain.JourneySnapshot{}, err
	}

	stop1 := findStop(t1.Stops, leg1.DestinationCode, leg1.DestinationName)
	if stop1 == nil {
		return domain.JourneySnapshot{}, fmt.Errorf("interchange station %s not found in NTES response for train %s", leg1.DestinationCode, leg1.TrainNumber)
	}

	delayMin := stop1.ArrivalDelayMin
	if delayMin == 0 && stop1.DepartureDelayMin != 0 {
		delayMin = stop1.DepartureDelayMin
	}

	loc := t1.LiveStatusBanner
	if t1.CurrentStation != "" {
		if loc != "" {
			loc = fmt.Sprintf("%s · Current: %s", loc, t1.CurrentStation)
		} else {
			loc = fmt.Sprintf("Current station: %s", t1.CurrentStation)
		}
	}

	secondPlatform := leg2.Platform
	if leg2.JourneyDate != "" {
		if t2, err2 := s.client.FetchTrainRunning(ctx, leg2.TrainNumber, leg2.JourneyDate); err2 == nil {
			if stop2 := findStop(t2.Stops, leg2.SourceCode, leg2.SourceName); stop2 != nil && stop2.Platform != "" {
				secondPlatform = stop2.Platform
			}
		}
	}

	return journeys.SubmitStatusUpdate(ctx, journeyID, domain.StatusUpdateInput{
		DelayMinutes:        delayMin,
		ObservedPlatform:    stop1.Platform,
		SecondTrainPlatform: secondPlatform,
		UpdateAvailable:     true,
		LastUpdatedMinAgo:   0,
		CurrentLocation:     loc,
		Source:              "ntes_live",
	})
}

// FindAlternativesFromNTES queries NTES Trains Between Stations for leg 2's corridor and
// returns trains ordered earliest-first relative to Train 1's expected arrival time.
func (s *NTESService) FindAlternativesFromNTES(ctx context.Context, journeys *JourneyService, journeyID string) (AlternateTrainsResponse, error) {
	snap, err := journeys.GetSnapshot(ctx, journeyID)
	if err != nil {
		return AlternateTrainsResponse{}, err
	}
	if len(snap.Journey.Legs) < 2 || snap.Risk == nil {
		return AlternateTrainsResponse{}, fmt.Errorf("journey has insufficient leg or risk data")
	}

	leg2 := snap.Journey.Legs[1]
	arrUTC := snap.Risk.FirstTrainExpectedArr
	reqTransferMin := snap.Risk.Transfer.TotalRequiredMinutes

	rawTrains, err := s.client.FetchTrainsBetweenStations(ctx, leg2.SourceCode, leg2.DestinationCode)
	if err != nil {
		return AlternateTrainsResponse{}, err
	}

	options := RankAlternateTrains(rawTrains, leg2.TrainNumber, arrUTC, reqTransferMin)
	if len(options) > 15 {
		options = options[:15]
	}

	return AlternateTrainsResponse{
		OriginCode:            leg2.SourceCode,
		DestinationCode:       leg2.DestinationCode,
		FirstTrainExpectedArr: arrUTC,
		RequiredTransferMin:   reqTransferMin,
		Trains:                options,
		FetchedAt:             time.Now().UTC(),
	}, nil
}

// RankAlternateTrains filters NTES trains for those departing at or after firstTrainArr
// (rolling past-midnight services to the next day) and sorts them earliest-first.
func RankAlternateTrains(
	raw []ntes.BetweenStationTrain,
	currentLeg2Train string,
	firstTrainArr time.Time,
	requiredTransferMin float64,
) []AlternateTrainOption {
	istLoc := time.FixedZone("IST", 5*3600+30*60)
	arrIST := firstTrainArr.In(istLoc)
	baseDay := time.Date(arrIST.Year(), arrIST.Month(), arrIST.Day(), 0, 0, 0, 0, istLoc)

	options := make([]AlternateTrainOption, 0, len(raw))
	for _, tr := range raw {
		if strings.EqualFold(strings.TrimSpace(tr.TrainNumber), strings.TrimSpace(currentLeg2Train)) {
			continue
		}
		var h, m int
		if _, err := fmt.Sscanf(tr.DepartureTime, "%d:%d", &h, &m); err != nil {
			continue
		}

		candidate := baseDay.Add(time.Duration(h)*time.Hour + time.Duration(m)*time.Minute)
		isNextDay := false
		if candidate.Before(arrIST) {
			candidate = candidate.Add(24 * time.Hour)
			isNextDay = true
		}

		if !runsOnWeekday(tr.DaysOfRun, candidate.Weekday()) {
			// If it doesn't run on that day, check the day after (up to +48h) so non-daily trains still appear accurately.
			candidate = candidate.Add(24 * time.Hour)
			isNextDay = true
			if !runsOnWeekday(tr.DaysOfRun, candidate.Weekday()) {
				continue
			}
		}

		waitMin := int(math.Round(candidate.Sub(arrIST).Minutes()))
		if waitMin < 0 {
			continue
		}

		options = append(options, AlternateTrainOption{
			TrainNumber:         tr.TrainNumber,
			TrainName:           tr.TrainName,
			ScheduleInfo:        tr.ScheduleInfo,
			DaysOfRun:           tr.DaysOfRun,
			OriginCode:          tr.OriginCode,
			DestinationCode:     tr.DestCode,
			DepartureTimestamp:  candidate.UTC(),
			DepartureTimeText:   tr.DepartureTime,
			ArrivalTimeText:     tr.ArrivalTime,
			Duration:            tr.Duration,
			Classes:             tr.Classes,
			MinutesAfterArrival: waitMin,
			CanMakeTransfer:     float64(waitMin) >= requiredTransferMin,
			IsNextDay:           isNextDay,
		})
	}

	sort.Slice(options, func(i, j int) bool {
		return options[i].DepartureTimestamp.Before(options[j].DepartureTimestamp)
	})
	return options
}

func runsOnWeekday(daysOfRun string, wd time.Weekday) bool {
	up := strings.ToUpper(strings.TrimSpace(daysOfRun))
	if up == "" || strings.Contains(up, "DAILY") {
		return true
	}
	dayNames := [...]string{"SUN", "MON", "TUE", "WED", "THU", "FRI", "SAT"}
	return strings.Contains(up, dayNames[wd])
}

func findCommonInterchanges(t1, t2 ntes.TrainRunningDetails) []CommonInterchange {
	byCode := make(map[string]ntes.StopInfo)
	byName := make(map[string]ntes.StopInfo)
	for i, s := range t2.Stops {
		// Train 2 must be boardable (not Train 2's final destination).
		if i == len(t2.Stops)-1 && len(t2.Stops) > 1 {
			continue
		}
		if s.StationCode != "" {
			byCode[strings.ToUpper(s.StationCode)] = s
		}
		if s.StationName != "" {
			byName[strings.ToUpper(s.StationName)] = s
		}
	}

	common := make([]CommonInterchange, 0)
	for i, s1 := range t1.Stops {
		// Train 1 must arrive here (skip Train 1's very first origin unless only 1 stop).
		if i == 0 && len(t1.Stops) > 1 {
			continue
		}
		var s2 ntes.StopInfo
		var matched bool
		if s1.StationCode != "" {
			s2, matched = byCode[strings.ToUpper(s1.StationCode)]
		}
		if !matched && s1.StationName != "" {
			s2, matched = byName[strings.ToUpper(s1.StationName)]
		}
		if !matched {
			continue
		}

		var gapPtr *int
		arr := s1.ScheduledArrival
		if arr == nil {
			arr = s1.ScheduledDeparture
		}
		dep := s2.ScheduledDeparture
		if dep == nil {
			dep = s2.ScheduledArrival
		}
		if arr != nil && dep != nil {
			gap := int(math.Round(dep.Sub(*arr).Minutes()))
			gapPtr = &gap
		}

		common = append(common, CommonInterchange{
			StationCode:           s1.StationCode,
			StationName:           s1.StationName,
			Train1Arrival:         arr,
			Train1ExpectedArrival: s1.ExpectedArrival,
			Train1DelayMin:        s1.ArrivalDelayMin,
			Train1Platform:        s1.Platform,
			Train2Departure:       dep,
			Train2Platform:        s2.Platform,
			ConnectionGapMin:      gapPtr,
		})
	}
	return common
}

func pickBestInterchange(common []CommonInterchange) string {
	if len(common) == 0 {
		return ""
	}
	// Prefer a station where Train 2 departs after Train 1 arrives with a realistic positive gap (>= 5 min).
	bestCode := common[0].StationCode
	bestScore := math.MaxFloat64
	for _, c := range common {
		if c.ConnectionGapMin == nil {
			continue
		}
		gap := *c.ConnectionGapMin
		if gap >= 5 && float64(gap) < bestScore {
			bestScore = float64(gap)
			bestCode = c.StationCode
		}
	}
	return bestCode
}

func findStop(stops []ntes.StopInfo, code, name string) *ntes.StopInfo {
	codeUp := strings.ToUpper(strings.TrimSpace(code))
	nameUp := strings.ToUpper(strings.TrimSpace(name))
	for i := range stops {
		if codeUp != "" && strings.EqualFold(stops[i].StationCode, codeUp) {
			return &stops[i]
		}
		if nameUp != "" && strings.EqualFold(stops[i].StationName, nameUp) {
			return &stops[i]
		}
	}
	return nil
}
