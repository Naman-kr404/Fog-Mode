package service

import (
	"context"
	"fmt"
	"math"
	"strings"
	"time"

	"fogmode/internal/domain"
	"fogmode/internal/risk"
	"github.com/google/uuid"
)

// JourneyService orchestrates journey lifecycle, real status updates, and risk evaluation.
type JourneyService struct {
	journeys domain.JourneyRepository
	stations domain.StationRepository
	riskRepo domain.RiskRepository
	cache    domain.StatusCache
	engine   *risk.Engine
	notifier *NotificationService
}

// NewJourneyService builds a JourneyService with all collaborating dependencies.
func NewJourneyService(
	journeys domain.JourneyRepository,
	stations domain.StationRepository,
	riskRepo domain.RiskRepository,
	cache domain.StatusCache,
	engine *risk.Engine,
	notifier *NotificationService,
) *JourneyService {
	return &JourneyService{
		journeys: journeys,
		stations: stations,
		riskRepo: riskRepo,
		cache:    cache,
		engine:   engine,
		notifier: notifier,
	}
}

func (s *JourneyService) ListStations(ctx context.Context) ([]domain.Station, error) {
	return s.stations.ListStations(ctx)
}

func (s *JourneyService) ListStationLayouts(ctx context.Context) ([]domain.StationLayout, error) {
	return s.stations.ListStationLayouts(ctx)
}

func (s *JourneyService) GetStationLayout(ctx context.Context, stationCode string) (domain.StationLayout, bool, error) {
	return s.stations.GetStationLayout(ctx, stationCode)
}

func (s *JourneyService) SaveStationLayout(ctx context.Context, layout domain.StationLayout) (domain.StationLayout, error) {
	// Reset crowd verification counts whenever a map is newly created or edited.
	layout.ConfirmedCount = 0
	layout.IncorrectCount = 0
	layout.FeedbackNotes = nil

	saved, err := s.stations.SaveStationLayout(ctx, layout)
	if err != nil {
		return domain.StationLayout{}, err
	}
	// Re-evaluate any active journeys transferring through this station so transfer times reflect the new layout.
	if list, err := s.journeys.List(ctx); err == nil {
		for _, j := range list {
			if len(j.Legs) >= 2 && strings.EqualFold(j.Legs[0].DestinationCode, saved.StationCode) {
				if u, err := s.resolveLatestUpdate(ctx, j); err == nil {
					_, _ = s.evaluateWithUpdate(ctx, j, u, time.Now().UTC())
				}
			}
		}
	}
	return saved, nil
}

// SubmitLayoutFeedback records whether a traveller confirmed or flagged a station platform map.
func (s *JourneyService) SubmitLayoutFeedback(ctx context.Context, stationCode string, input domain.LayoutFeedbackInput) (domain.StationLayout, bool, error) {
	layout, found, err := s.stations.GetStationLayout(ctx, stationCode)
	if err != nil || !found {
		return domain.StationLayout{}, found, err
	}

	if input.Accurate {
		layout.ConfirmedCount++
	} else {
		layout.IncorrectCount++
	}

	comment := strings.TrimSpace(input.Comment)
	if comment != "" {
		layout.FeedbackNotes = append([]string{comment}, layout.FeedbackNotes...)
		if len(layout.FeedbackNotes) > 10 {
			layout.FeedbackNotes = layout.FeedbackNotes[:10]
		}
	}

	saved, err := s.stations.SaveStationLayout(ctx, layout)
	if err != nil {
		return domain.StationLayout{}, true, err
	}
	return saved, true, nil
}

func (s *JourneyService) ListJourneys(ctx context.Context) ([]domain.Journey, error) {
	return s.journeys.List(ctx)
}

func (s *JourneyService) CreateJourney(ctx context.Context, input domain.Journey, initialDelayMin int) (domain.JourneySnapshot, error) {
	if len(input.Legs) < 2 {
		return domain.JourneySnapshot{}, fmt.Errorf("a connecting journey requires at least 2 legs")
	}
	if input.ID == "" {
		input.ID = uuid.NewString()
	}
	if input.Status == "" {
		input.Status = domain.JourneyMonitoring
	}
	if input.Preferences.WalkingSpeed == "" {
		input.Preferences.WalkingSpeed = domain.WalkingNormal
	}
	if input.Preferences.SafetyBufferMin < 0 {
		input.Preferences.SafetyBufferMin = 5
	}
	if input.ActiveAlert == "" {
		input.ActiveAlert = domain.RiskLow
	}
	if input.Title == "" {
		input.Title = fmt.Sprintf("%s → %s → %s", input.Legs[0].SourceCode, input.Legs[0].DestinationCode, input.Legs[1].DestinationCode)
	}

	created, err := s.journeys.Create(ctx, input)
	if err != nil {
		return domain.JourneySnapshot{}, err
	}

	now := time.Now().UTC()
	leg1 := created.Legs[0]
	initialUpdate := domain.TrainStatusUpdate{
		TrainNumber:      leg1.TrainNumber,
		StationCode:      leg1.DestinationCode,
		CurrentLocation:  "Initial scheduled/reported status",
		DelayMinutes:     initialDelayMin,
		ExpectedArrival:  leg1.ScheduledArrival.Add(time.Duration(initialDelayMin) * time.Minute),
		ObservedPlatform: leg1.Platform,
		UpdateAvailable:  true,
		UpdatedAt:        now,
		Source:           "passenger_input",
	}
	_ = s.riskRepo.SaveTrainUpdate(ctx, created.ID, initialUpdate)
	_ = s.cache.SetTrainUpdate(ctx, created.ID, initialUpdate)

	return s.evaluateWithUpdate(ctx, created, initialUpdate, now)
}

func (s *JourneyService) DeleteJourney(ctx context.Context, id string) error {
	return s.journeys.Delete(ctx, id)
}

// GetSnapshot returns the current snapshot for a journey, evaluating from its latest stored status.
func (s *JourneyService) GetSnapshot(ctx context.Context, id string) (domain.JourneySnapshot, error) {
	journey, err := s.journeys.GetByID(ctx, id)
	if err != nil {
		return domain.JourneySnapshot{}, err
	}

	update, err := s.resolveLatestUpdate(ctx, journey)
	if err != nil {
		return domain.JourneySnapshot{}, err
	}

	if r, ok, err := s.cache.GetRiskAssessment(ctx, id); err == nil && ok {
		notifs, _ := s.riskRepo.ListNotifications(ctx, id)
		return domain.JourneySnapshot{
			Journey:       journey,
			LatestUpdate:  &update,
			Risk:          r,
			Notifications: notifs,
		}, nil
	}

	return s.evaluateWithUpdate(ctx, journey, update, time.Now().UTC())
}

// SubmitStatusUpdate records a new running-status observation and re-evaluates connection risk + hysteresis.
func (s *JourneyService) SubmitStatusUpdate(ctx context.Context, id string, input domain.StatusUpdateInput) (domain.JourneySnapshot, error) {
	journey, err := s.journeys.GetByID(ctx, id)
	if err != nil {
		return domain.JourneySnapshot{}, err
	}
	if len(journey.Legs) < 2 {
		return domain.JourneySnapshot{}, fmt.Errorf("journey %s has fewer than 2 legs", id)
	}

	now := time.Now().UTC()
	leg1 := journey.Legs[0]

	if input.SecondTrainPlatform != "" {
		journey.Legs[1].Platform = input.SecondTrainPlatform
	}
	if input.ObservedPlatform != "" {
		journey.Legs[0].Platform = input.ObservedPlatform
	}
	if input.SecondTrainPlatform != "" || input.ObservedPlatform != "" {
		journey, err = s.journeys.Update(ctx, journey)
		if err != nil {
			return domain.JourneySnapshot{}, err
		}
	}

	staleMin := input.LastUpdatedMinAgo
	if staleMin < 0 {
		staleMin = 0
	}

	platform := journey.Legs[0].Platform
	if input.ObservedPlatform != "" {
		platform = input.ObservedPlatform
	}

	loc := input.CurrentLocation
	if loc == "" {
		if !input.UpdateAvailable {
			loc = "Live running status currently unavailable"
		} else if input.DelayMinutes > 0 {
			loc = fmt.Sprintf("Running %d min behind schedule", input.DelayMinutes)
		} else {
			loc = "Running on schedule"
		}
	}

	src := input.Source
	if src == "" {
		src = "passenger_input"
	}

	update := domain.TrainStatusUpdate{
		TrainNumber:        leg1.TrainNumber,
		StationCode:        leg1.DestinationCode,
		CurrentLocation:    loc,
		DelayMinutes:       input.DelayMinutes,
		DelayTrendMinPerHr: input.DelayTrendMinPerHr,
		ExpectedArrival:    leg1.ScheduledArrival.Add(time.Duration(input.DelayMinutes) * time.Minute),
		ObservedPlatform:   platform,
		UpdateAvailable:    input.UpdateAvailable,
		UpdatedAt:          now.Add(-time.Duration(staleMin) * time.Minute),
		Source:             src,
	}

	_ = s.riskRepo.SaveTrainUpdate(ctx, journey.ID, update)
	_ = s.cache.SetTrainUpdate(ctx, journey.ID, update)

	return s.evaluateWithUpdate(ctx, journey, update, now)
}

// UpdatePreferences updates transfer preferences (walking speed, luggage, accessibility, buffer) and recalculates.
func (s *JourneyService) UpdatePreferences(ctx context.Context, id string, prefs domain.PassengerPreferences) (domain.JourneySnapshot, error) {
	journey, err := s.journeys.GetByID(ctx, id)
	if err != nil {
		return domain.JourneySnapshot{}, err
	}
	if prefs.WalkingSpeed != "" {
		journey.Preferences.WalkingSpeed = prefs.WalkingSpeed
	}
	if prefs.SafetyBufferMin >= 0 {
		journey.Preferences.SafetyBufferMin = prefs.SafetyBufferMin
	}
	journey.Preferences.HasHeavyLuggage = prefs.HasHeavyLuggage
	journey.Preferences.NeedsAccessibility = prefs.NeedsAccessibility

	journey, err = s.journeys.Update(ctx, journey)
	if err != nil {
		return domain.JourneySnapshot{}, err
	}

	update, err := s.resolveLatestUpdate(ctx, journey)
	if err != nil {
		return domain.JourneySnapshot{}, err
	}
	return s.evaluateWithUpdate(ctx, journey, update, time.Now().UTC())
}

func (s *JourneyService) resolveLatestUpdate(ctx context.Context, journey domain.Journey) (domain.TrainStatusUpdate, error) {
	if u, ok, err := s.cache.GetTrainUpdate(ctx, journey.ID); err == nil && ok && u != nil {
		return *u, nil
	}
	if u, err := s.riskRepo.GetLatestTrainUpdate(ctx, journey.ID); err == nil && u != nil {
		return *u, nil
	}
	leg1 := journey.Legs[0]
	return domain.TrainStatusUpdate{
		TrainNumber:      leg1.TrainNumber,
		StationCode:      leg1.DestinationCode,
		CurrentLocation:  "Scheduled baseline",
		DelayMinutes:     0,
		ExpectedArrival:  leg1.ScheduledArrival,
		ObservedPlatform: leg1.Platform,
		UpdateAvailable:  true,
		UpdatedAt:        time.Now().UTC(),
		Source:           "baseline",
	}, nil
}

func (s *JourneyService) evaluateWithUpdate(
	ctx context.Context,
	journey domain.Journey,
	update domain.TrainStatusUpdate,
	now time.Time,
) (domain.JourneySnapshot, error) {
	if len(journey.Legs) < 2 {
		return domain.JourneySnapshot{}, fmt.Errorf("journey %s has fewer than 2 legs", journey.ID)
	}

	leg1 := journey.Legs[0]
	leg2 := journey.Legs[1]

	fromPlatform := leg1.Platform
	if update.ObservedPlatform != "" {
		fromPlatform = update.ObservedPlatform
	}

	station, err := s.stations.GetStationByCode(ctx, leg1.DestinationCode)
	if err != nil {
		return domain.JourneySnapshot{}, err
	}

	var transferPtr *domain.PlatformTransfer
	if tf, found, err := s.stations.GetPlatformTransfer(ctx, leg1.DestinationCode, fromPlatform, leg2.Platform); err == nil && found {
		transferPtr = &tf
	} else if layout, ok, err := s.stations.GetStationLayout(ctx, leg1.DestinationCode); err == nil && ok {
		transferPtr = estimateTransferFromLayout(layout, fromPlatform, leg2.Platform)
	}

	transferBreakdown := risk.CalculateTransferTime(station, transferPtr, fromPlatform, leg2.Platform, journey.Preferences)
	assessment := s.engine.Evaluate(journey, update, transferBreakdown, now)

	decision := risk.EvaluateAlertHysteresis(journey.ActiveAlert, journey.LastAlertAt, assessment, now)
	assessment.HysteresisDecision = decision.Reason

	if decision.EffectiveAlertLevel != journey.ActiveAlert || decision.ShouldNotify {
		journey.ActiveAlert = decision.EffectiveAlertLevel
		if decision.ShouldNotify {
			t := now
			journey.LastAlertAt = &t
			_, _ = s.notifier.DispatchAlert(ctx, journey, assessment, decision)
		}
		journey, _ = s.journeys.Update(ctx, journey)
	}

	_ = s.riskRepo.SaveRiskAssessment(ctx, assessment)
	_ = s.cache.SetRiskAssessment(ctx, journey.ID, assessment)

	notifs, _ := s.riskRepo.ListNotifications(ctx, journey.ID)

	snapshot := domain.JourneySnapshot{
		Journey:       journey,
		LatestUpdate:  &update,
		Risk:          &assessment,
		Notifications: notifs,
	}

	s.notifier.BroadcastSnapshot(snapshot)
	return snapshot, nil
}

func estimateTransferFromLayout(layout domain.StationLayout, fromPlatform, toPlatform string) *domain.PlatformTransfer {
	fromClean := strings.TrimSpace(fromPlatform)
	toClean := strings.TrimSpace(toPlatform)
	if fromClean == "" || toClean == "" || strings.EqualFold(fromClean, toClean) {
		return nil
	}
	var fromBlock, toBlock *domain.PlatformBlock
	pathType := "footbridge"
	for i := range layout.Blocks {
		b := &layout.Blocks[i]
		if b.Kind == "underpass" {
			pathType = "underpass"
		}
		if b.Kind != "platform" && b.Kind != "" {
			continue
		}
		if strings.EqualFold(strings.TrimSpace(b.PlatformNumber), fromClean) {
			fromBlock = b
		}
		if strings.EqualFold(strings.TrimSpace(b.PlatformNumber), toClean) {
			toBlock = b
		}
	}
	if fromBlock == nil || toBlock == nil {
		return nil
	}
	cx1 := float64(fromBlock.X) + float64(fromBlock.Width)/2.0
	cy1 := float64(fromBlock.Y) + float64(fromBlock.Height)/2.0
	cx2 := float64(toBlock.X) + float64(toBlock.Width)/2.0
	cy2 := float64(toBlock.Y) + float64(toBlock.Height)/2.0
	pxDist := math.Hypot(cx2-cx1, cy2-cy1)
	// Map 1px on station diagram roughly to 1 meter; minimum 3 min, maximum 15 min.
	meters := int(math.Max(40, math.Round(pxDist)))
	estMin := int(math.Min(15, math.Max(3, math.Round(pxDist/32.0))))
	return &domain.PlatformTransfer{
		StationCode:      layout.StationCode,
		FromPlatform:     fromClean,
		ToPlatform:       toClean,
		EstimatedMinutes: estMin,
		DistanceMeters:   meters,
		PathType:         pathType,
	}
}
