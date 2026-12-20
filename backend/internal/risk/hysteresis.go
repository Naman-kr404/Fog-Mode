package risk

import (
	"fmt"
	"time"

	"fogmode/internal/domain"
)

const (
	hysteresisBand = 0.10 // Miss probability must drop 10% below tier threshold to de-escalate.
	alertCooldown  = 4 * time.Minute
)

// HysteresisDecision captures whether an alert should fire, remain latched, or clear.
type HysteresisDecision struct {
	EffectiveAlertLevel domain.RiskLevel
	ShouldNotify        bool
	Reason              string
}

// EvaluateAlertHysteresis applies threshold hysteresis and timing awareness so small arrival
// fluctuations do not repeatedly toggle between Safe and Risky or spam passengers prematurely.
func EvaluateAlertHysteresis(
	currentActive domain.RiskLevel,
	lastAlertAt *time.Time,
	assessment domain.RiskAssessment,
	now time.Time,
) HysteresisDecision {
	if currentActive == "" {
		currentActive = domain.RiskLow
	}

	rawRank := riskRank(assessment.RiskLevel)
	activeRank := riskRank(currentActive)

	// 1. Escalation path
	if rawRank > activeRank {
		// Suppress early low-urgency Medium alerts when departure is still far (> 120 min)
		// unless reliability is low or miss probability is clearly elevated (> 0.35).
		if assessment.RiskLevel == domain.RiskMedium &&
			assessment.TimeUntilDepartureMin > 120 &&
			assessment.MissProbability < 0.35 {
			return HysteresisDecision{
				EffectiveAlertLevel: currentActive,
				ShouldNotify:        false,
				Reason: fmt.Sprintf(
					"Early Medium risk suppressed (>120m to departure, %.0f%% miss prob) to avoid premature panic",
					assessment.MissProbability*100,
				),
			}
		}

		return HysteresisDecision{
			EffectiveAlertLevel: assessment.RiskLevel,
			ShouldNotify:        true,
			Reason: fmt.Sprintf(
				"Escalated %s -> %s (miss prob %.0f%%, margin %.1fm)",
				currentActive, assessment.RiskLevel, assessment.MissProbability*100, assessment.ConnectionMarginMin,
			),
		}
	}

	// 2. De-escalation path with hysteresis band
	if rawRank < activeRank {
		// Require cooldown before downgrading a latched alert.
		if lastAlertAt != nil && now.Sub(*lastAlertAt) < 2*time.Minute {
			return HysteresisDecision{
				EffectiveAlertLevel: currentActive,
				ShouldNotify:        false,
				Reason: fmt.Sprintf(
					"Hysteresis latched at %s (within 2m stabilization window despite raw %s)",
					currentActive, assessment.RiskLevel,
				),
			}
		}

		deescalateCeiling := tierEntryThreshold(currentActive) - hysteresisBand
		if assessment.MissProbability <= deescalateCeiling {
			return HysteresisDecision{
				EffectiveAlertLevel: assessment.RiskLevel,
				ShouldNotify:        assessment.RiskLevel == domain.RiskLow && activeRank >= riskRank(domain.RiskHigh),
				Reason: fmt.Sprintf(
					"Recovered %s -> %s (miss prob %.0f%% cleared hysteresis floor %.0f%%)",
					currentActive, assessment.RiskLevel, assessment.MissProbability*100, deescalateCeiling*100,
				),
			}
		}

		return HysteresisDecision{
			EffectiveAlertLevel: currentActive,
			ShouldNotify:        false,
			Reason: fmt.Sprintf(
				"Hysteresis held at %s (miss prob %.0f%% above recovery floor %.0f%%)",
				currentActive, assessment.MissProbability*100, deescalateCeiling*100,
			),
		}
	}

	// 3. Same tier: check if cooldown elapsed for high/critical reminders
	if activeRank >= riskRank(domain.RiskHigh) && lastAlertAt != nil && now.Sub(*lastAlertAt) >= alertCooldown {
		return HysteresisDecision{
			EffectiveAlertLevel: currentActive,
			ShouldNotify:        false,
			Reason: fmt.Sprintf(
				"Alert steady at %s (already notified; suppressing duplicate notification)",
				currentActive,
			),
		}
	}

	return HysteresisDecision{
		EffectiveAlertLevel: currentActive,
		ShouldNotify:        false,
		Reason:              fmt.Sprintf("Steady at %s (no state transition)", currentActive),
	}
}

func riskRank(level domain.RiskLevel) int {
	switch level {
	case domain.RiskLow:
		return 0
	case domain.RiskMedium:
		return 1
	case domain.RiskHigh:
		return 2
	case domain.RiskCritical:
		return 3
	default:
		return 0
	}
}

func tierEntryThreshold(level domain.RiskLevel) float64 {
	switch level {
	case domain.RiskCritical:
		return 0.75
	case domain.RiskHigh:
		return 0.50
	case domain.RiskMedium:
		return 0.25
	default:
		return 0.0
	}
}
