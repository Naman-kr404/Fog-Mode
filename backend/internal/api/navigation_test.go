package api

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"fogmode/internal/cache"
	"fogmode/internal/domain"
	"fogmode/internal/ntes"
	"fogmode/internal/repository/memory"
	"fogmode/internal/risk"
	"fogmode/internal/service"
	"go.uber.org/zap"
)

func TestGetNavigationLayoutAndRouteSteps(t *testing.T) {
	store := memory.NewStore()
	store.SaveNavigationLayout(context.Background(), domain.StationNavigationLayout{
		StationID:  "JTJ",
		Version:    2,
		UpdatedAt:  "2026-12-20T00:00:00Z",
		TraceCount: 6,
		UserCount:  4,
		Nodes: []domain.NavigationNode{
			{NodeID: "ent_1", Type: "entrance", Lat: 12.5690, Lon: 78.5730, UserCount: 4, Confidence: 0.9},
			{NodeID: "bridge_1", Type: "bridge", Lat: 12.5691, Lon: 78.5733, UserCount: 4, Confidence: 0.95},
			{NodeID: "pf_3_acc_1", Type: "platform_access", Lat: 12.5692, Lon: 78.5735, PlatformLabel: "3", UserCount: 4, Confidence: 0.9},
			{NodeID: "pf_3_board_1", Type: "boarding_zone", Lat: 12.5692, Lon: 78.5740, PlatformLabel: "3", UserCount: 3, Confidence: 0.85},
		},
		Edges: []domain.NavigationEdge{
			{FromNode: "ent_1", ToNode: "bridge_1", DistanceM: 35, LevelChangeM: 7.8},
			{FromNode: "bridge_1", ToNode: "pf_3_acc_1", DistanceM: 28, LevelChangeM: -7.8},
			{FromNode: "pf_3_acc_1", ToNode: "pf_3_board_1", DistanceM: 54, LevelChangeM: 0},
		},
		Platforms: map[string]domain.PlatformAnchorIndex{
			"3": {
				AccessNodeIDs:       []string{"pf_3_acc_1"},
				BoardingZoneNodeIDs: []string{"pf_3_board_1"},
			},
		},
	})

	c := cache.NewMemoryCache()
	js := service.NewJourneyService(store, store, store, c, risk.NewEngine(), service.NewNotificationService(store))
	h := NewHandler(js, service.NewNotificationService(store), service.NewNTESService(ntes.NewClient()), "memory").
		WithNavigationLayouts(store, "dynamodb:station_layouts")
	r := NewRouter(h, "*", zap.NewNop())

	req := httptest.NewRequest(http.MethodGet, "/api/v1/stations/JTJ/navigation?platform=3", nil)
	w := httptest.NewRecorder()
	r.ServeHTTP(w, req)

	if w.Code != http.StatusOK {
		t.Fatalf("expected 200 on navigation layout, got %d: %s", w.Code, w.Body.String())
	}

	var resp domain.StationNavigationLayout
	if err := json.Unmarshal(w.Body.Bytes(), &resp); err != nil {
		t.Fatalf("decode failed: %v", err)
	}
	if len(resp.RouteSteps) < 3 {
		t.Fatalf("expected at least 3 route steps (start, bridge, pf 3, boarding), got %+v", resp.RouteSteps)
	}
	joined := ""
	for _, st := range resp.RouteSteps {
		joined += strings.ToLower(st.Instruction) + " | "
	}
	if !strings.Contains(joined, "footover bridge") || !strings.Contains(joined, "platform 3") || !strings.Contains(joined, "boarding zone") {
		t.Fatalf("unexpected route instructions: %s", joined)
	}
}

func TestGetCrowdsourcedMapWithCoordinatesAndFOBWaypoints(t *testing.T) {
	store := memory.NewStore()
	csView := store.CrowdsourcedMapStore()
	lat1, lon1 := 7.89, 9.07
	lat3, lon3 := 7.8904, 9.0702
	_, err := csView.SaveStationLayout(context.Background(), domain.StationLayout{
		StationCode:   "JTJ",
		StationName:   "Jolarpettai Junction",
		CanvasWidth:   720,
		CanvasHeight:  380,
		Source:        "crowdsourced_station_layouts",
		SourceVersion: 2,
		UserCount:     4,
		Blocks: []domain.PlatformBlock{
			{
				ID:             "cs-pf-1",
				Kind:           "platform",
				PlatformNumber: "1",
				Label:          "PF 1",
				X:              190,
				Y:              50,
				Width:          340,
				Height:         42,
				Lat:            &lat1,
				Lon:            &lon1,
			},
			{
				ID:             "cs-pf-3",
				Kind:           "platform",
				PlatformNumber: "3",
				Label:          "PF 3",
				X:              190,
				Y:              160,
				Width:          340,
				Height:         42,
				Lat:            &lat3,
				Lon:            &lon3,
			},
			{
				ID:             "cs-bridge-1",
				Kind:           "footbridge",
				PlatformNumber: "FOB",
				Label:          "Foot Overbridge",
				X:              338,
				Y:              38,
				Width:          44,
				Height:         176,
				Coordinates: []domain.BridgeWaypoint{
					{PlatformNumber: "1", Lat: lat1, Lon: lon1, X: 360, Y: 71},
					{PlatformNumber: "3", Lat: lat3, Lon: lon3, X: 360, Y: 181},
				},
			},
		},
	})
	if err != nil {
		t.Fatalf("save failed: %v", err)
	}

	c := cache.NewMemoryCache()
	js := service.NewJourneyService(store, store, store, c, risk.NewEngine(), service.NewNotificationService(store))
	h := NewHandler(js, service.NewNotificationService(store), service.NewNTESService(ntes.NewClient()), "memory").
		WithCrowdsourcedMaps(csView, "dynamodb:crowdsourced_map")
	r := NewRouter(h, "*", zap.NewNop())

	req := httptest.NewRequest(http.MethodGet, "/api/v1/stations/JTJ/crowdsourced-map", nil)
	w := httptest.NewRecorder()
	r.ServeHTTP(w, req)

	if w.Code != http.StatusOK {
		t.Fatalf("expected 200, got %d: %s", w.Code, w.Body.String())
	}

	var got domain.StationLayout
	if err := json.Unmarshal(w.Body.Bytes(), &got); err != nil {
		t.Fatalf("decode failed: %v", err)
	}
	if got.Source != "crowdsourced_station_layouts" || len(got.Blocks) != 3 {
		t.Fatalf("unexpected crowdsourced map: %+v", got)
	}
	fob := got.Blocks[2]
	if len(fob.Coordinates) != 2 || fob.Coordinates[0].Lat != 7.89 || fob.Coordinates[0].Lon != 9.07 {
		t.Fatalf("expected FOB waypoints per platform, got %+v", fob.Coordinates)
	}

	// Verify GET /api/v1/stations/JTJ/combined-map compares manual vs crowdsourced
	_, err = store.SaveStationLayout(context.Background(), domain.StationLayout{
		StationCode:  "JTJ",
		StationName:  "Jolarpettai Junction",
		CanvasWidth:  720,
		CanvasHeight: 380,
		Blocks: []domain.PlatformBlock{
			{ID: "m-pf1", Kind: "platform", PlatformNumber: "1", X: 185, Y: 50, Width: 340, Height: 42},
			{ID: "m-pf3", Kind: "platform", PlatformNumber: "3", X: 185, Y: 160, Width: 340, Height: 42},
			{ID: "m-fob", Kind: "footbridge", PlatformNumber: "FOB", X: 335, Y: 38, Width: 44, Height: 176},
		},
	})
	if err != nil {
		t.Fatalf("save manual failed: %v", err)
	}

	combReq := httptest.NewRequest(http.MethodGet, "/api/v1/stations/JTJ/combined-map", nil)
	combW := httptest.NewRecorder()
	r.ServeHTTP(combW, combReq)
	if combW.Code != http.StatusOK {
		t.Fatalf("expected 200 on combined-map, got %d: %s", combW.Code, combW.Body.String())
	}

	var combined domain.StationLayout
	if err := json.Unmarshal(combW.Body.Bytes(), &combined); err != nil {
		t.Fatalf("decode combined failed: %v", err)
	}
	if combined.VerifiedCount != 3 || combined.UnverifiedCount != 0 {
		t.Fatalf("expected 3 green verified blocks, got verified=%d unverified=%d", combined.VerifiedCount, combined.UnverifiedCount)
	}
	for _, blk := range combined.Blocks {
		if blk.VerificationColor != "green" {
			t.Fatalf("expected green block %s, got %s", blk.ID, blk.VerificationColor)
		}
	}
}
