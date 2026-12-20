package risk

import (
	"fmt"
	"math"
	"time"

	"fogmode/internal/domain"
)

// Engine evaluates connection risk for multi-leg train journeys using margin physics,
// statistical delay uncertainty, and staleness penalties.
type Engine struct{}

// NewEngine returns a stateless Connection Risk Prediction Engine.
func NewEngine() *Engine {
	return &Engine{}
}

// Evaluate computes the RiskAssessment for the connection between leg 0 (arriving) and leg 1 (departing).
func (e *Engine) Evaluate(
	journey domain.Journey,
	update domain.TrainStatusUpdate,
	transfer domain.TransferBreakdown,
	now time.Time,
) domain.RiskAssessment {
	if len(journey.Legs) < 2 {
		return domain.RiskAssessment{
			JourneyID:   journey.ID,
			RiskLevel:   domain.RiskLow,
			RiskLabel:   "Insufficient legs",
			EvaluatedAt: now,
		}
	}

	leg1 := journey.Legs[0]
	leg2 := journey.Legs[1]

	scheduledConnMin := leg2.ScheduledDeparture.Sub(leg1.ScheduledArrival).Minutes()
	expectedArr := update.ExpectedArrival
	if expectedArr.IsZero() {
		expectedArr = leg1.ScheduledArrival.Add(time.Duration(update.DelayMinutes) * time.Minute)
	}

	stalenessMin := math.Max(0, now.Sub(update.UpdatedAt).Minutes())
	if !update.UpdateAvailable && stalenessMin < 20 {
		stalenessMin = 20
	}

	// If live telemetry is stale and the train was accelerating in delay, project conservative drift
	// rather than assuming an unmonitored train stays frozen at its last delay.
	effectiveArr := expectedArr
	if stalenessMin > 10 && update.DelayTrendMinPerHr > 0 {
		driftMin := math.Min(10.0, (stalenessMin/60.0)*update.DelayTrendMinPerHr*0.5)
		effectiveArr = effectiveArr.Add(time.Duration(driftMin * float64(time.Minute)))
	}

	actualAvailableMin := leg2.ScheduledDeparture.Sub(effectiveArr).Minutes()
	marginMin := actualAvailableMin - transfer.TotalRequiredMinutes
	timeUntilDepartureMin := leg2.ScheduledDeparture.Sub(now).Minutes()

	sigma := computeUncertaintySigma(effectiveArr, now, stalenessMin, update, transfer.PlatformKnown)
	missProb := computeMissProbability(marginMin, sigma)
	riskLevel, riskLabel := classifyRisk(missProb, marginMin)
	reliability, reliabilityNote := assessReliability(update.UpdateAvailable, stalenessMin, transfer.PlatformKnown)
	recommendation := buildRecommendation(riskLevel, marginMin, missProb, transfer, reliability)

	return domain.RiskAssessment{
		JourneyID:              journey.ID,
		ScheduledConnectionMin: round1(scheduledConnMin),
		ActualAvailableMin:     round1(actualAvailableMin),
		ConnectionMarginMin:    round1(marginMin),
		MissProbability:        round3(missProb),
		UncertaintySigmaMin:    round1(sigma),
		StalenessMinutes:       round1(stalenessMin),
		RiskLevel:              riskLevel,
		RiskLabel:              riskLabel,
		Recommendation:         recommendation,
		Reliability:            reliability,
		ReliabilityNote:        reliabilityNote,
		Transfer:               transfer,
		FirstTrainDelayMin:     update.DelayMinutes,
		FirstTrainExpectedArr:  effectiveArr,
		SecondTrainDeparture:   leg2.ScheduledDeparture,
		TimeUntilDepartureMin:  round1(timeUntilDepartureMin),
		EvaluatedAt:            now,
	}
}

func computeUncertaintySigma(
	expectedArr time.Time,
	now time.Time,
	stalenessMin float64,
	update domain.TrainStatusUpdate,
	platformKnown bool,
) float64 {
	// Base arrival jitter (operational recovery/slowdowns).
	sigma := 3.0

	// Remaining transit distance uncertainty: longer remaining run time admits wider delay swings.
	remainingMin := math.Max(0, expectedArr.Sub(now).Minutes())
	sigma += math.Min(7.0, remainingMin*0.05)

	// Staleness penalty: missing or old telemetry sharply degrades confidence.
	if !update.UpdateAvailable {
		sigma += 6.0
	}
	if stalenessMin > 5 {
		sigma += math.Min(12.0, (stalenessMin-5.0)*0.40)
	}

	// Delay acceleration penalty: if delay has been climbing rapidly, variance widens.
	if update.DelayTrendMinPerHr > 5 {
		sigma += math.Min(5.0, update.DelayTrendMinPerHr*0.20)
	}

	// Unknown platform adds transfer uncertainty.
	if !platformKnown {
		sigma += 2.5
	}

	return math.Max(2.0, sigma)
}

func computeMissProbability(marginMin, sigma float64) float64 {
	// Normal survival function: P(arrival_error > marginMin) = 0.5 * erfc(marginMin / (sigma * sqrt(2))).
	z := marginMin / (sigma * math.Sqrt2)
	p := 0.5 * math.Erfc(z)
	return math.Min(0.99, math.Max(0.01, p))
}

func classifyRisk(missProb, marginMin float64) (domain.RiskLevel, string) {
	switch {
	case missProb >= 0.75 || marginMin <= -4.0:
		return domain.RiskCritical, "Critical — Likely Missed"
	case missProb >= 0.50:
		return domain.RiskHigh, "High Risk — Action Needed"
	case missProb >= 0.25:
		return domain.RiskMedium, "Medium Risk — Caution"
	default:
		return domain.RiskLow, "Low Risk — Safe"
	}
}

func assessReliability(updateAvailable bool, stalenessMin float64, platformKnown bool) (domain.ReliabilityLevel, string) {
	if !updateAvailable || stalenessMin >= 15 {
		return domain.ReliabilityLow, fmt.Sprintf("Low reliability: train telemetry is %.0f min old or unavailable; uncertainty widened.", stalenessMin)
	}
	if stalenessMin >= 6 || !platformKnown {
		if !platformKnown {
			return domain.ReliabilityMedium, "Moderate reliability: platform assignment not confirmed; conservative transfer buffer applied."
		}
		return domain.ReliabilityMedium, fmt.Sprintf("Moderate reliability: last update received %.0f min ago.", stalenessMin)
	}
	return domain.ReliabilityHigh, "High reliability: fresh train telemetry and confirmed platform transfer path."
}

func buildRecommendation(
	level domain.RiskLevel,
	marginMin float64,
	missProb float64,
	transfer domain.TransferBreakdown,
	reliability domain.ReliabilityLevel,
) string {
	pct := int(math.Round(missProb * 100))
	switch level {
	case domain.RiskCritical:
		return fmt.Sprintf("Connection likely missed (%d%% miss probability, margin %.1f min). Review alternative services before reaching %s.", pct, marginMin, transfer.StationCode)
	case domain.RiskHigh:
		return fmt.Sprintf("High connection risk (%d%% miss probability). Prepare to move immediately toward Platform %s (~%.0f min walk) and keep an alternative train ready.", pct, transfer.ToPlatform, transfer.AdjustedTransferMin)
	case domain.RiskMedium:
		if reliability == domain.ReliabilityLow {
			return fmt.Sprintf("Caution (%d%% miss probability). Telemetry is stale—monitor closely and prepare for a brisk transfer to Platform %s.", pct, transfer.ToPlatform)
		}
		return fmt.Sprintf("Connection is tight (%d%% miss probability, margin %.1f min). Move promptly to Platform %s on arrival.", pct, marginMin, transfer.ToPlatform)
	default:
		return fmt.Sprintf("Connection looks safe (%d%% miss probability, margin +%.1f min). Normal transfer to Platform %s.", pct, marginMin, transfer.ToPlatform)
	}
}

func round1(v float64) float64 {
	return math.Round(v*10) / 10
}

func round3(v float64) float64 {
	return math.Round(v*1000) / 1000
}
