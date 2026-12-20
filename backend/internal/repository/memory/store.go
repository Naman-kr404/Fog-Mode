package memory

import (
	"context"
	"errors"
	"fmt"
	"sort"
	"strings"
	"sync"
	"time"

	"fogmode/internal/domain"
	"github.com/google/uuid"
)

var (
	ErrNotFound = errors.New("record not found")
)

// Store provides a thread-safe in-memory implementation of the repository interfaces.
type Store struct {
	mu            sync.RWMutex
	journeys      map[string]domain.Journey
	stations      map[string]domain.Station
	transfers     map[string]domain.PlatformTransfer
	layouts       map[string]domain.StationLayout
	updates       map[string][]domain.TrainStatusUpdate
	assessments   map[string][]domain.RiskAssessment
	notifications map[string][]domain.AlertNotification
	telemetry      map[string][]domain.StationTelemetryChunk
	navLayouts     map[string]domain.StationNavigationLayout
	crowdsourced   map[string]domain.StationLayout
}

// NewStore creates and seeds an in-memory repository store.
func NewStore() *Store {
	s := &Store{
		journeys:      make(map[string]domain.Journey),
		stations:      make(map[string]domain.Station),
		transfers:     make(map[string]domain.PlatformTransfer),
		layouts:       make(map[string]domain.StationLayout),
		updates:       make(map[string][]domain.TrainStatusUpdate),
		assessments:   make(map[string][]domain.RiskAssessment),
		notifications: make(map[string][]domain.AlertNotification),
		telemetry:    make(map[string][]domain.StationTelemetryChunk),
		navLayouts:   make(map[string]domain.StationNavigationLayout),
		crowdsourced: make(map[string]domain.StationLayout),
	}
	s.seed()
	return s
}

func (s *Store) seed() {
	stations := []domain.Station{
		{ID: uuid.NewString(), Code: "SBC", Name: "KSR Bengaluru City Junction", Latitude: 12.9781, Longitude: 77.5714, PlatformCount: 10, HasFootbridge: true, HasUnderpass: true},
		{ID: uuid.NewString(), Code: "JTJ", Name: "Jolarpettai Junction", Latitude: 12.5698, Longitude: 78.5736, PlatformCount: 5, HasFootbridge: true, HasUnderpass: false},
		{ID: uuid.NewString(), Code: "MAS", Name: "MGR Chennai Central", Latitude: 13.0827, Longitude: 80.2750, PlatformCount: 12, HasFootbridge: true, HasUnderpass: true},
		{ID: uuid.NewString(), Code: "NDLS", Name: "New Delhi", Latitude: 28.6429, Longitude: 77.2191, PlatformCount: 16, HasFootbridge: true, HasUnderpass: true},
		{ID: uuid.NewString(), Code: "CNB", Name: "Kanpur Central", Latitude: 26.4539, Longitude: 80.3510, PlatformCount: 10, HasFootbridge: true, HasUnderpass: false},
		{ID: uuid.NewString(), Code: "LKO", Name: "Lucknow Charbagh NR", Latitude: 26.8318, Longitude: 80.9191, PlatformCount: 9, HasFootbridge: true, HasUnderpass: true},
		{ID: uuid.NewString(), Code: "CSMT", Name: "Mumbai CSMT", Latitude: 18.9398, Longitude: 72.8355, PlatformCount: 18, HasFootbridge: true, HasUnderpass: true},
		{ID: uuid.NewString(), Code: "PUNE", Name: "Pune Junction", Latitude: 18.5289, Longitude: 73.8744, PlatformCount: 6, HasFootbridge: true, HasUnderpass: false},
		{ID: uuid.NewString(), Code: "SUR", Name: "Solapur", Latitude: 17.6688, Longitude: 75.8992, PlatformCount: 5, HasFootbridge: true, HasUnderpass: false},
	}
	for _, st := range stations {
		s.stations[st.Code] = st
	}

	transfers := []domain.PlatformTransfer{
		{StationCode: "JTJ", FromPlatform: "1", ToPlatform: "5", EstimatedMinutes: 9, DistanceMeters: 260, PathType: "footbridge"},
		{StationCode: "JTJ", FromPlatform: "2", ToPlatform: "5", EstimatedMinutes: 8, DistanceMeters: 220, PathType: "footbridge"},
		{StationCode: "JTJ", FromPlatform: "2", ToPlatform: "4", EstimatedMinutes: 6, DistanceMeters: 165, PathType: "footbridge"},
		{StationCode: "JTJ", FromPlatform: "3", ToPlatform: "5", EstimatedMinutes: 6, DistanceMeters: 150, PathType: "footbridge"},
		{StationCode: "JTJ", FromPlatform: "4", ToPlatform: "5", EstimatedMinutes: 3, DistanceMeters: 60, PathType: "island_platform"},
		{StationCode: "CNB", FromPlatform: "1", ToPlatform: "9", EstimatedMinutes: 12, DistanceMeters: 380, PathType: "footbridge"},
		{StationCode: "CNB", FromPlatform: "3", ToPlatform: "7", EstimatedMinutes: 9, DistanceMeters: 270, PathType: "footbridge"},
		{StationCode: "CNB", FromPlatform: "2", ToPlatform: "6", EstimatedMinutes: 8, DistanceMeters: 230, PathType: "footbridge"},
		{StationCode: "PUNE", FromPlatform: "1", ToPlatform: "6", EstimatedMinutes: 10, DistanceMeters: 300, PathType: "footbridge"},
		{StationCode: "PUNE", FromPlatform: "2", ToPlatform: "4", EstimatedMinutes: 6, DistanceMeters: 150, PathType: "footbridge"},
	}
	for _, tf := range transfers {
		s.transfers[transferKey(tf.StationCode, tf.FromPlatform, tf.ToPlatform)] = tf
		rev := tf
		rev.FromPlatform, rev.ToPlatform = tf.ToPlatform, tf.FromPlatform
		s.transfers[transferKey(rev.StationCode, rev.FromPlatform, rev.ToPlatform)] = rev
	}

	now := time.Now().UTC().Truncate(time.Minute)
	istLoc := time.FixedZone("IST", 5*3600+30*60)
	istDate := now.In(istLoc).Format("2006-01-02")
	leg1Arr := now.Add(45 * time.Minute)
	leg2Dep := leg1Arr.Add(30 * time.Minute)
	defaultID := "sbc-jtj-mas"
	s.journeys[defaultID] = domain.Journey{
		ID:     defaultID,
		UserID: "passenger",
		Title:  "Bengaluru → Jolarpettai → Chennai",
		Status: domain.JourneyMonitoring,
		Preferences: domain.PassengerPreferences{
			WalkingSpeed:    domain.WalkingNormal,
			SafetyBufferMin: 5,
		},
		Legs: []domain.JourneyLeg{
			{
				ID:                 uuid.NewString(),
				JourneyID:          defaultID,
				LegOrder:           1,
				TrainNumber:        "12608",
				TrainName:          "Lalbagh Express",
				JourneyDate:        istDate,
				SourceCode:         "SBC",
				SourceName:         "KSR Bengaluru City Junction",
				DestinationCode:    "JTJ",
				DestinationName:    "Jolarpettai Junction",
				ScheduledDeparture: now.Add(-110 * time.Minute),
				ScheduledArrival:   leg1Arr,
				Platform:           "2",
			},
			{
				ID:                 uuid.NewString(),
				JourneyID:          defaultID,
				LegOrder:           2,
				TrainNumber:        "12610",
				TrainName:          "Chennai Express",
				JourneyDate:        istDate,
				SourceCode:         "JTJ",
				SourceName:         "Jolarpettai Junction",
				DestinationCode:    "MAS",
				DestinationName:    "MGR Chennai Central",
				ScheduledDeparture: leg2Dep,
				ScheduledArrival:   leg2Dep.Add(195 * time.Minute),
				Platform:           "5",
			},
		},
		ActiveAlert: domain.RiskLow,
		CreatedAt:   now,
		UpdatedAt:   now,
	}

	s.updates[defaultID] = []domain.TrainStatusUpdate{
		{
			TrainNumber:        "12608",
			StationCode:        "JTJ",
			CurrentLocation:    "User-reported initial delay",
			DelayMinutes:       18,
			DelayTrendMinPerHr: 0,
			ExpectedArrival:    leg1Arr.Add(18 * time.Minute),
			ObservedPlatform:   "2",
			UpdateAvailable:    true,
			UpdatedAt:          now.Add(-2 * time.Minute),
			Source:             "passenger_input",
		},
	}
}

func transferKey(station, from, to string) string {
	return fmt.Sprintf("%s:%s->%s", strings.ToUpper(station), strings.TrimSpace(from), strings.TrimSpace(to))
}

func (s *Store) Create(_ context.Context, journey domain.Journey) (domain.Journey, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if journey.ID == "" {
		journey.ID = uuid.NewString()
	}
	now := time.Now().UTC()
	if journey.CreatedAt.IsZero() {
		journey.CreatedAt = now
	}
	journey.UpdatedAt = now
	for i := range journey.Legs {
		if journey.Legs[i].ID == "" {
			journey.Legs[i].ID = uuid.NewString()
		}
		journey.Legs[i].JourneyID = journey.ID
		journey.Legs[i].LegOrder = i + 1
	}
	s.journeys[journey.ID] = cloneJourney(journey)
	return cloneJourney(journey), nil
}

func (s *Store) GetByID(_ context.Context, id string) (domain.Journey, error) {
	s.mu.RLock()
	defer s.mu.RUnlock()
	j, ok := s.journeys[id]
	if !ok {
		return domain.Journey{}, ErrNotFound
	}
	return cloneJourney(j), nil
}

func (s *Store) List(_ context.Context) ([]domain.Journey, error) {
	s.mu.RLock()
	defer s.mu.RUnlock()
	list := make([]domain.Journey, 0, len(s.journeys))
	for _, j := range s.journeys {
		list = append(list, cloneJourney(j))
	}
	sort.Slice(list, func(i, j int) bool {
		return list[i].CreatedAt.Before(list[j].CreatedAt)
	})
	return list, nil
}

func (s *Store) Update(_ context.Context, journey domain.Journey) (domain.Journey, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if _, ok := s.journeys[journey.ID]; !ok {
		return domain.Journey{}, ErrNotFound
	}
	journey.UpdatedAt = time.Now().UTC()
	s.journeys[journey.ID] = cloneJourney(journey)
	return cloneJourney(journey), nil
}

func (s *Store) Delete(_ context.Context, id string) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	if _, ok := s.journeys[id]; !ok {
		return ErrNotFound
	}
	delete(s.journeys, id)
	delete(s.updates, id)
	delete(s.assessments, id)
	delete(s.notifications, id)
	return nil
}

func (s *Store) ListStations(_ context.Context) ([]domain.Station, error) {
	s.mu.RLock()
	defer s.mu.RUnlock()
	out := make([]domain.Station, 0, len(s.stations))
	for _, st := range s.stations {
		out = append(out, st)
	}
	sort.Slice(out, func(i, j int) bool { return out[i].Code < out[j].Code })
	return out, nil
}

func (s *Store) GetStationByCode(_ context.Context, code string) (domain.Station, error) {
	s.mu.RLock()
	defer s.mu.RUnlock()
	st, ok := s.stations[strings.ToUpper(strings.TrimSpace(code))]
	if !ok {
		return domain.Station{
			Code:          strings.ToUpper(code),
			Name:          strings.ToUpper(code),
			PlatformCount: 6,
			HasFootbridge: true,
		}, nil
	}
	return st, nil
}

func (s *Store) GetPlatformTransfer(_ context.Context, stationCode, fromPlatform, toPlatform string) (domain.PlatformTransfer, bool, error) {
	s.mu.RLock()
	defer s.mu.RUnlock()
	tf, ok := s.transfers[transferKey(stationCode, fromPlatform, toPlatform)]
	return tf, ok, nil
}

func (s *Store) ListStationLayouts(_ context.Context) ([]domain.StationLayout, error) {
	s.mu.RLock()
	defer s.mu.RUnlock()
	out := make([]domain.StationLayout, 0, len(s.layouts))
	for _, l := range s.layouts {
		out = append(out, cloneLayout(l))
	}
	sort.Slice(out, func(i, j int) bool { return out[i].StationCode < out[j].StationCode })
	return out, nil
}

func (s *Store) GetStationLayout(_ context.Context, stationCode string) (domain.StationLayout, bool, error) {
	s.mu.RLock()
	defer s.mu.RUnlock()
	l, ok := s.layouts[strings.ToUpper(strings.TrimSpace(stationCode))]
	if !ok {
		return domain.StationLayout{}, false, nil
	}
	return cloneLayout(l), true, nil
}

func (s *Store) SaveStationLayout(_ context.Context, layout domain.StationLayout) (domain.StationLayout, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	code := strings.ToUpper(strings.TrimSpace(layout.StationCode))
	if code == "" {
		return domain.StationLayout{}, errors.New("station_code is required")
	}
	layout.StationCode = code
	if layout.StationName == "" {
		if st, ok := s.stations[code]; ok {
			layout.StationName = st.Name
		} else {
			layout.StationName = code
		}
	}
	if layout.CanvasWidth <= 0 {
		layout.CanvasWidth = 720
	}
	if layout.CanvasHeight <= 0 {
		layout.CanvasHeight = 380
	}
	layout.UpdatedAt = time.Now().UTC()
	for i := range layout.Blocks {
		if layout.Blocks[i].ID == "" {
			layout.Blocks[i].ID = uuid.NewString()
		}
		if layout.Blocks[i].Kind == "" {
			layout.Blocks[i].Kind = "platform"
		}
	}
	s.layouts[code] = cloneLayout(layout)
	return cloneLayout(layout), nil
}

func cloneLayout(l domain.StationLayout) domain.StationLayout {
	cp := l
	cp.Blocks = make([]domain.PlatformBlock, len(l.Blocks))
	copy(cp.Blocks, l.Blocks)
	if len(l.FeedbackNotes) > 0 {
		cp.FeedbackNotes = make([]string, len(l.FeedbackNotes))
		copy(cp.FeedbackNotes, l.FeedbackNotes)
	}
	return cp
}

func (s *Store) SaveTrainUpdate(_ context.Context, journeyID string, update domain.TrainStatusUpdate) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	hist := append(s.updates[journeyID], update)
	if len(hist) > 50 {
		hist = hist[len(hist)-50:]
	}
	s.updates[journeyID] = hist
	return nil
}

func (s *Store) GetLatestTrainUpdate(_ context.Context, journeyID string) (*domain.TrainStatusUpdate, error) {
	s.mu.RLock()
	defer s.mu.RUnlock()
	hist := s.updates[journeyID]
	if len(hist) == 0 {
		return nil, nil
	}
	u := hist[len(hist)-1]
	return &u, nil
}

func (s *Store) SaveRiskAssessment(_ context.Context, assessment domain.RiskAssessment) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	hist := append(s.assessments[assessment.JourneyID], assessment)
	if len(hist) > 50 {
		hist = hist[len(hist)-50:]
	}
	s.assessments[assessment.JourneyID] = hist
	return nil
}

func (s *Store) GetLatestRiskAssessment(_ context.Context, journeyID string) (*domain.RiskAssessment, error) {
	s.mu.RLock()
	defer s.mu.RUnlock()
	hist := s.assessments[journeyID]
	if len(hist) == 0 {
		return nil, nil
	}
	a := hist[len(hist)-1]
	return &a, nil
}

func (s *Store) SaveNotification(_ context.Context, notification domain.AlertNotification) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.notifications[notification.JourneyID] = append([]domain.AlertNotification{notification}, s.notifications[notification.JourneyID]...)
	if len(s.notifications[notification.JourneyID]) > 30 {
		s.notifications[notification.JourneyID] = s.notifications[notification.JourneyID][:30]
	}
	return nil
}

func (s *Store) ListNotifications(_ context.Context, journeyID string) ([]domain.AlertNotification, error) {
	s.mu.RLock()
	defer s.mu.RUnlock()
	src := s.notifications[journeyID]
	out := make([]domain.AlertNotification, len(src))
	copy(out, src)
	return out, nil
}

func (s *Store) SaveTelemetryChunk(_ context.Context, chunk domain.StationTelemetryChunk) (domain.StationTelemetryChunk, error) {
	normalized, err := chunk.Normalize(time.Now().UTC())
	if err != nil {
		return domain.StationTelemetryChunk{}, err
	}

	s.mu.Lock()
	defer s.mu.Unlock()
	s.telemetry[normalized.StationDateKey] = append([]domain.StationTelemetryChunk{normalized}, s.telemetry[normalized.StationDateKey]...)
	return normalized, nil
}

func (s *Store) ListStationTelemetry(_ context.Context, stationCode, date string, limit int) ([]domain.StationTelemetryChunk, error) {
	code := strings.ToUpper(strings.TrimSpace(stationCode))
	if code == "" {
		return nil, errors.New("station_code is required")
	}
	if strings.TrimSpace(date) == "" {
		date = time.Now().UTC().Format("2006-01-02")
	}
	if limit <= 0 || limit > 200 {
		limit = 50
	}

	pk := fmt.Sprintf("%s#%s", code, date)
	nowUnix := time.Now().UTC().Unix()

	s.mu.RLock()
	defer s.mu.RUnlock()
	src := s.telemetry[pk]
	out := make([]domain.StationTelemetryChunk, 0, len(src))
	for _, ch := range src {
		if ch.ExpiresAt > 0 && ch.ExpiresAt <= nowUnix {
			continue
		}
		out = append(out, ch)
		if len(out) >= limit {
			break
		}
	}
	return out, nil
}

func (s *Store) SaveNavigationLayout(_ context.Context, layout domain.StationNavigationLayout) {
	code := strings.ToUpper(strings.TrimSpace(layout.StationID))
	if code == "" {
		return
	}
	layout.StationID = code
	s.mu.Lock()
	defer s.mu.Unlock()
	s.navLayouts[code] = layout
}

func (s *Store) GetNavigationLayout(_ context.Context, stationID string) (domain.StationNavigationLayout, bool, error) {
	code := strings.ToUpper(strings.TrimSpace(stationID))
	s.mu.RLock()
	defer s.mu.RUnlock()
	layout, ok := s.navLayouts[code]
	return layout, ok, nil
}

// CrowdsourcedMapStore returns a StationLayoutStore view backed by the separate in-memory crowdsourced maps store.
func (s *Store) CrowdsourcedMapStore() domain.StationLayoutStore {
	return &memCrowdsourcedMapView{store: s}
}

type memCrowdsourcedMapView struct {
	store *Store
}

func (v *memCrowdsourcedMapView) ListStationLayouts(_ context.Context) ([]domain.StationLayout, error) {
	v.store.mu.RLock()
	defer v.store.mu.RUnlock()
	out := make([]domain.StationLayout, 0, len(v.store.crowdsourced))
	for _, item := range v.store.crowdsourced {
		out = append(out, item)
	}
	sort.Slice(out, func(i, j int) bool {
		return out[i].StationCode < out[j].StationCode
	})
	return out, nil
}

func (v *memCrowdsourcedMapView) GetStationLayout(_ context.Context, stationCode string) (domain.StationLayout, bool, error) {
	code := strings.ToUpper(strings.TrimSpace(stationCode))
	v.store.mu.RLock()
	defer v.store.mu.RUnlock()
	item, ok := v.store.crowdsourced[code]
	return item, ok, nil
}

func (v *memCrowdsourcedMapView) SaveStationLayout(_ context.Context, layout domain.StationLayout) (domain.StationLayout, error) {
	code := strings.ToUpper(strings.TrimSpace(layout.StationCode))
	if code == "" {
		return domain.StationLayout{}, errors.New("station_code is required")
	}
	layout.StationCode = code
	layout.UpdatedAt = time.Now().UTC()
	v.store.mu.Lock()
	defer v.store.mu.Unlock()
	v.store.crowdsourced[code] = layout
	return layout, nil
}

func cloneJourney(j domain.Journey) domain.Journey {
	cp := j
	cp.Legs = make([]domain.JourneyLeg, len(j.Legs))
	copy(cp.Legs, j.Legs)
	if j.LastAlertAt != nil {
		t := *j.LastAlertAt
		cp.LastAlertAt = &t
	}
	return cp
}
