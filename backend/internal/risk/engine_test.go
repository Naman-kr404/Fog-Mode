package risk

import (
	"testing"
	"time"

	"fogmode/internal/domain"
)

func sampleJourney(dep2OffsetMin int) domain.Journey {
	base := time.Date(2026, 12, 14, 10, 30, 0, 0, time.UTC)
	return domain.Journey{
		ID:    "j-1",
		Title: "Bengaluru -> Jolarpettai -> Chennai",
		Preferences: domain.PassengerPreferences{
			WalkingSpeed:    domain.WalkingNormal,
			SafetyBufferMin: 5,
		},
		Legs: []domain.JourneyLeg{
			{
				ID:                 "leg-1",
				LegOrder:           1,
				TrainNumber:        "12608",
				TrainName:          "Lalbagh Express",
				SourceCode:         "SBC",
				DestinationCode:    "JTJ",
				ScheduledDeparture: base.Add(-120 * time.Minute),
				ScheduledArrival:   base, // 10:30
				Platform:           "2",
			},
			{
				ID:                 "leg-2",
				LegOrder:           2,
				TrainNumber:        "12610",
				TrainName:          "Chennai Express",
				SourceCode:         "JTJ",
				DestinationCode:    "MAS",
				ScheduledDeparture: base.Add(time.Duration(dep2OffsetMin) * time.Minute), // 11:00 when 30
				ScheduledArrival:   base.Add(180 * time.Minute),
				Platform:           "5",
			},
		},
	}
}

func TestCalculateTransferTime(t *testing.T) {
	station := domain.Station{Code: "JTJ", Name: "Jolarpettai", PlatformCount: 5, HasFootbridge: true}
	known := &domain.PlatformTransfer{
		StationCode:      "JTJ",
		FromPlatform:     "2",
		ToPlatform:       "5",
		EstimatedMinutes: 8,
		DistanceMeters:   220,
		PathType:         "footbridge",
	}

	normal := CalculateTransferTime(station, known, "2", "5", domain.PassengerPreferences{
		WalkingSpeed:    domain.WalkingNormal,
		SafetyBufferMin: 5,
	})
	if normal.AdjustedTransferMin != 8 || normal.TotalRequiredMinutes != 13 || !normal.PlatformKnown {
		t.Fatalf("unexpected normal transfer breakdown: %+v", normal)
	}

	luggage := CalculateTransferTime(station, known, "2", "5", domain.PassengerPreferences{
		WalkingSpeed:    domain.WalkingNormal,
		HasHeavyLuggage: true,
		SafetyBufferMin: 5,
	})
	if luggage.AdjustedTransferMin != 10 || luggage.TotalRequiredMinutes != 15 {
		t.Fatalf("expected +2m luggage adjustment, got %+v", luggage)
	}

	unknown := CalculateTransferTime(station, nil, "", "5", domain.PassengerPreferences{
		WalkingSpeed:    domain.WalkingNormal,
		SafetyBufferMin: 5,
	})
	if unknown.PlatformKnown || unknown.BaseTransferMinutes < 9 {
		t.Fatalf("expected conservative unknown platform fallback, got %+v", unknown)
	}
}

func TestEvaluateRiskMatchesCoreExample(t *testing.T) {
	engine := NewEngine()
	journey := sampleJourney(30) // 10:30 arrival, 11:00 departure
	station := domain.Station{Code: "JTJ", PlatformCount: 5, HasFootbridge: true}
	transfer := CalculateTransferTime(station, &domain.PlatformTransfer{
		StationCode:      "JTJ",
		FromPlatform:     "2",
		ToPlatform:       "5",
		EstimatedMinutes: 8,
		DistanceMeters:   220,
		PathType:         "footbridge",
	}, "2", "5", journey.Preferences)

	now := journey.Legs[0].ScheduledArrival.Add(-15 * time.Minute) // 10:15

	// Case 1: 18 min late -> expected 10:48 -> 12 min available < 13 min required -> margin -1 min -> High/Critical risk
	updateLate := domain.TrainStatusUpdate{
		TrainNumber:     "12608",
		DelayMinutes:    18,
		ExpectedArrival: journey.Legs[0].ScheduledArrival.Add(18 * time.Minute),
		UpdateAvailable: true,
		UpdatedAt:       now.Add(-1 * time.Minute),
	}
	resLate := engine.Evaluate(journey, updateLate, transfer, now)
	if resLate.ActualAvailableMin != 12 {
		t.Fatalf("expected 12m available, got %.1f", resLate.ActualAvailableMin)
	}
	if resLate.ConnectionMarginMin != -1 {
		t.Fatalf("expected -1m margin, got %.1f", resLate.ConnectionMarginMin)
	}
	if resLate.RiskLevel != domain.RiskHigh && resLate.RiskLevel != domain.RiskCritical {
		t.Fatalf("expected high/critical risk, got %s (prob %.2f)", resLate.RiskLevel, resLate.MissProbability)
	}

	// Case 2: On time -> expected 10:30 -> 30 min available - 13 min required -> +17 min margin -> Low risk
	updateOnTime := domain.TrainStatusUpdate{
		TrainNumber:     "12608",
		DelayMinutes:    0,
		ExpectedArrival: journey.Legs[0].ScheduledArrival,
		UpdateAvailable: true,
		UpdatedAt:       now.Add(-1 * time.Minute),
	}
	resOnTime := engine.Evaluate(journey, updateOnTime, transfer, now)
	if resOnTime.RiskLevel != domain.RiskLow {
		t.Fatalf("expected low risk when on time, got %s", resOnTime.RiskLevel)
	}
}

func TestStaleUpdatesIncreaseUncertainty(t *testing.T) {
	engine := NewEngine()
	journey := sampleJourney(30)
	station := domain.Station{Code: "JTJ", PlatformCount: 5, HasFootbridge: true}
	transfer := CalculateTransferTime(station, nil, "2", "5", journey.Preferences)
	now := journey.Legs[0].ScheduledArrival.Add(-10 * time.Minute)

	fresh := engine.Evaluate(journey, domain.TrainStatusUpdate{
		DelayMinutes:    10,
		ExpectedArrival: journey.Legs[0].ScheduledArrival.Add(10 * time.Minute),
		UpdateAvailable: true,
		UpdatedAt:       now.Add(-1 * time.Minute),
	}, transfer, now)

	stale := engine.Evaluate(journey, domain.TrainStatusUpdate{
		DelayMinutes:    10,
		ExpectedArrival: journey.Legs[0].ScheduledArrival.Add(10 * time.Minute),
		UpdateAvailable: false,
		UpdatedAt:       now.Add(-25 * time.Minute),
	}, transfer, now)

	if stale.UncertaintySigmaMin <= fresh.UncertaintySigmaMin {
		t.Fatalf("expected stale sigma (%.1f) > fresh sigma (%.1f)", stale.UncertaintySigmaMin, fresh.UncertaintySigmaMin)
	}
	if stale.Reliability != domain.ReliabilityLow {
		t.Fatalf("expected low reliability for stale unavailable update, got %s", stale.Reliability)
	}
}

func TestAlertHysteresisPreventsFlapping(t *testing.T) {
	now := time.Now()
	last := now.Add(-5 * time.Minute)

	// Currently at High (entry threshold 0.50). If raw drops to Medium with 0.46 (only 4% below 0.50),
	// hysteresis should keep it latched at High instead of flipping immediately.
	decision := EvaluateAlertHysteresis(domain.RiskHigh, &last, domain.RiskAssessment{
		RiskLevel:             domain.RiskMedium,
		MissProbability:       0.46,
		ConnectionMarginMin:   0.5,
		TimeUntilDepartureMin: 40,
	}, now)

	if decision.EffectiveAlertLevel != domain.RiskHigh {
		t.Fatalf("expected hysteresis to latch at high, got %s (%s)", decision.EffectiveAlertLevel, decision.Reason)
	}

	// Once probability drops to 0.35 (below 0.50 - 0.10 = 0.40 floor), allow de-escalation.
	recovered := EvaluateAlertHysteresis(domain.RiskHigh, &last, domain.RiskAssessment{
		RiskLevel:             domain.RiskMedium,
		MissProbability:       0.35,
		ConnectionMarginMin:   2.5,
		TimeUntilDepartureMin: 40,
	}, now)
	if recovered.EffectiveAlertLevel != domain.RiskMedium {
		t.Fatalf("expected recovery to medium once below hysteresis floor, got %s (%s)", recovered.EffectiveAlertLevel, recovered.Reason)
	}
}
