package risk

import (
	"fmt"
	"math"
	"strings"

	"fogmode/internal/domain"
)

// CalculateTransferTime computes the platform transfer breakdown and required transfer duration
// accounting for station layout, unknown platforms, passenger walking speed, luggage, and accessibility.
func CalculateTransferTime(
	station domain.Station,
	transfer *domain.PlatformTransfer,
	fromPlatform string,
	toPlatform string,
	prefs domain.PassengerPreferences,
) domain.TransferBreakdown {
	fromClean := strings.TrimSpace(fromPlatform)
	toClean := strings.TrimSpace(toPlatform)

	baseMin := 8.0
	pathType := "estimated_interchange"
	platformKnown := false
	explanationParts := make([]string, 0, 4)

	switch {
	case fromClean != "" && toClean != "" && strings.EqualFold(fromClean, toClean):
		baseMin = 2.0
		pathType = "same_platform"
		platformKnown = true
		explanationParts = append(explanationParts, fmt.Sprintf("Same platform (%s): minimal cross-platform walk", fromClean))
	case transfer != nil:
		baseMin = float64(transfer.EstimatedMinutes)
		pathType = transfer.PathType
		platformKnown = true
		explanationParts = append(explanationParts, fmt.Sprintf("Platform %s to %s via %s (~%dm)", fromClean, toClean, transfer.PathType, transfer.DistanceMeters))
	case fromClean != "" && toClean != "":
		// Both platforms specified, but no exact matrix row exists: estimate from platform separation & station size.
		baseMin = estimateFromPlatformNumbers(station, fromClean, toClean)
		pathType = defaultStationPath(station)
		platformKnown = true
		explanationParts = append(explanationParts, fmt.Sprintf("Estimated %s transfer between Platform %s and Platform %s", pathType, fromClean, toClean))
	default:
		// Conservative fallback when platform assignment is unannounced or missing.
		baseMin = conservativeUnknownTransfer(station)
		pathType = "conservative_unknown"
		platformKnown = false
		explanationParts = append(explanationParts, fmt.Sprintf("Platform assignment incomplete at %s; applying conservative %.0f min interchange estimate", station.Code, baseMin))
	}

	speedFactor := walkingSpeedMultiplier(prefs.WalkingSpeed)
	adjusted := baseMin * speedFactor
	if speedFactor != 1.0 {
		explanationParts = append(explanationParts, fmt.Sprintf("walking profile '%s' (%.2fx)", prefs.WalkingSpeed, speedFactor))
	}

	if prefs.HasHeavyLuggage && prefs.WalkingSpeed != domain.WalkingLuggage {
		adjusted += 2.0
		explanationParts = append(explanationParts, "+2m for heavy luggage")
	}
	if prefs.NeedsAccessibility && prefs.WalkingSpeed != domain.WalkingAssisted {
		adjusted += 3.0
		explanationParts = append(explanationParts, "+3m for step-free / lift access")
	}

	adjusted = math.Round(adjusted*10) / 10

	buffer := float64(prefs.SafetyBufferMin)
	if prefs.SafetyBufferMin < 0 {
		buffer = 5.0
	}

	totalRequired := math.Round((adjusted+buffer)*10) / 10

	return domain.TransferBreakdown{
		StationCode:          station.Code,
		FromPlatform:         displayPlatform(fromClean),
		ToPlatform:           displayPlatform(toClean),
		PathType:             pathType,
		BaseTransferMinutes:  baseMin,
		AdjustedTransferMin:  adjusted,
		SafetyBufferMinutes:  buffer,
		TotalRequiredMinutes: totalRequired,
		PlatformKnown:        platformKnown,
		TransferExplanation:  strings.Join(explanationParts, "; "),
	}
}

func walkingSpeedMultiplier(speed domain.WalkingSpeed) float64 {
	switch speed {
	case domain.WalkingFast:
		return 0.80
	case domain.WalkingLuggage:
		return 1.30
	case domain.WalkingAssisted:
		return 1.60
	default:
		return 1.00
	}
}

func defaultStationPath(station domain.Station) string {
	if station.HasUnderpass {
		return "underpass"
	}
	if station.HasFootbridge {
		return "footbridge"
	}
	return "concourse"
}

func conservativeUnknownTransfer(station domain.Station) float64 {
	if station.PlatformCount >= 8 {
		return 11.0
	}
	if station.PlatformCount >= 4 {
		return 9.0
	}
	return 7.0
}

func estimateFromPlatformNumbers(station domain.Station, from, to string) float64 {
	var fNum, tNum int
	_, errF := fmt.Sscanf(from, "%d", &fNum)
	_, errT := fmt.Sscanf(to, "%d", &tNum)
	if errF == nil && errT == nil {
		diff := math.Abs(float64(fNum - tNum))
		return math.Min(14.0, math.Max(4.0, 4.0+diff*1.5))
	}
	return conservativeUnknownTransfer(station)
}

func displayPlatform(p string) string {
	if p == "" {
		return "TBD"
	}
	return p
}
