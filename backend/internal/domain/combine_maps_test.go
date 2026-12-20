package domain

import "testing"

func TestCombineStationMapsMatchingGreenAndMismatchRed(t *testing.T) {
	lat1, lon1 := 7.89, 9.07
	lat2, lon2 := 7.8904, 9.0702

	manual := &StationLayout{
		StationCode:  "JTJ",
		StationName:  "Jolarpettai Junction",
		CanvasWidth:  720,
		CanvasHeight: 380,
		Blocks: []PlatformBlock{
			{ID: "m1", Kind: "platform", PlatformNumber: "1", Label: "PF 1", X: 180, Y: 50, Width: 340, Height: 42},
			{ID: "m2", Kind: "platform", PlatformNumber: "2", Label: "PF 2", X: 180, Y: 160, Width: 340, Height: 42},
			// Missing from crowdsourced -> should be red (unverified)
			{ID: "m3", Kind: "platform", PlatformNumber: "3", Label: "PF 3", X: 180, Y: 260, Width: 340, Height: 42},
			// FOB placed far left (x=80) while crowdsourced says center/right (x=500) -> red (unverified)
			{ID: "mfob", Kind: "footbridge", PlatformNumber: "FOB", Label: "Foot Overbridge", X: 80, Y: 40, Width: 44, Height: 270},
		},
	}

	crowdsourced := &StationLayout{
		StationCode:   "JTJ",
		StationName:   "Jolarpettai Junction",
		CanvasWidth:   720,
		CanvasHeight:  380,
		SourceVersion: 2,
		UserCount:     5,
		Blocks: []PlatformBlock{
			{ID: "c1", Kind: "platform", PlatformNumber: "1", X: 190, Y: 50, Width: 340, Height: 42, Lat: &lat1, Lon: &lon1, UserCount: 5, Confidence: 0.95},
			{ID: "c2", Kind: "platform", PlatformNumber: "2", X: 190, Y: 160, Width: 340, Height: 42, Lat: &lat2, Lon: &lon2, UserCount: 4, Confidence: 0.9},
			{
				ID: "cfob", Kind: "footbridge", PlatformNumber: "FOB", X: 500, Y: 38, Width: 44, Height: 176, UserCount: 5, Confidence: 0.92,
				Coordinates: []BridgeWaypoint{
					{PlatformNumber: "1", Lat: lat1, Lon: lon1, X: 522, Y: 71},
					{PlatformNumber: "2", Lat: lat2, Lon: lon2, X: 522, Y: 181},
				},
			},
		},
	}

	combined, ok := CombineStationMaps(manual, crowdsourced)
	if !ok {
		t.Fatalf("expected combined map")
	}
	if combined.Source != "combined" {
		t.Fatalf("expected source=combined, got %s", combined.Source)
	}
	if combined.VerifiedCount != 2 || combined.UnverifiedCount != 2 {
		t.Fatalf("expected 2 verified and 2 unverified blocks, got verified=%d unverified=%d", combined.VerifiedCount, combined.UnverifiedCount)
	}

	byID := map[string]PlatformBlock{}
	for _, b := range combined.Blocks {
		byID[b.ID] = b
	}

	if byID["m1"].VerificationColor != "green" || byID["m2"].VerificationColor != "green" {
		t.Fatalf("expected PF 1 & PF 2 green, got %s and %s", byID["m1"].VerificationColor, byID["m2"].VerificationColor)
	}
	if byID["m3"].VerificationColor != "red" || byID["m3"].VerificationStatus != "unverified" {
		t.Fatalf("expected PF 3 red when missing crowdsourced data, got %+v", byID["m3"])
	}
	if byID["mfob"].VerificationColor != "red" || byID["mfob"].SuggestedPlacement == nil {
		t.Fatalf("expected mismatched FOB red with suggested placement, got %+v", byID["mfob"])
	}
	if byID["mfob"].SuggestedPlacement.X != 500 {
		t.Fatalf("expected suggested FOB X=500, got %d", byID["mfob"].SuggestedPlacement.X)
	}
}

func TestCombineStationMapsManualOnlyAllRedUnverified(t *testing.T) {
	manual := &StationLayout{
		StationCode:  "CNB",
		CanvasWidth:  720,
		CanvasHeight: 380,
		Blocks: []PlatformBlock{
			{ID: "m1", Kind: "platform", PlatformNumber: "1", X: 60, Y: 50, Width: 340, Height: 42},
			{ID: "mfob", Kind: "footbridge", PlatformNumber: "FOB", X: 260, Y: 30, Width: 44, Height: 200},
		},
	}

	combined, ok := CombineStationMaps(manual, nil)
	if !ok {
		t.Fatalf("expected manual_only combined map")
	}
	if combined.Source != "manual_only" || combined.VerifiedCount != 0 || combined.UnverifiedCount != 2 {
		t.Fatalf("expected all unverified red when no crowdsourced data, got %+v", combined)
	}
	for _, b := range combined.Blocks {
		if b.VerificationColor != "red" || b.VerificationStatus != "unverified" {
			t.Fatalf("expected red unverified block, got %+v", b)
		}
	}
}
