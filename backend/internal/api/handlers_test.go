package api

import (
	"bytes"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"

	"fogmode/internal/cache"
	"fogmode/internal/domain"
	"fogmode/internal/ntes"
	"fogmode/internal/repository/memory"
	"fogmode/internal/risk"
	"fogmode/internal/service"
	"go.uber.org/zap"
)

func setupTestRouter() http.Handler {
	store := memory.NewStore()
	c := cache.NewMemoryCache()
	engine := risk.NewEngine()
	notifier := service.NewNotificationService(store)
	ntesSvc := service.NewNTESService(ntes.NewClient())
	js := service.NewJourneyService(store, store, store, c, engine, notifier)
	h := NewHandler(js, notifier, ntesSvc, "memory")
	return NewRouter(h, "*", zap.NewNop())
}

func TestJourneyLifecycleAndStatusUpdates(t *testing.T) {
	r := setupTestRouter()

	req := httptest.NewRequest(http.MethodGet, "/health", nil)
	w := httptest.NewRecorder()
	r.ServeHTTP(w, req)
	if w.Code != http.StatusOK {
		t.Fatalf("expected 200 on /health, got %d", w.Code)
	}

	req = httptest.NewRequest(http.MethodGet, "/api/v1/journeys/sbc-jtj-mas", nil)
	w = httptest.NewRecorder()
	r.ServeHTTP(w, req)
	if w.Code != http.StatusOK {
		t.Fatalf("expected 200 on seeded journey, got %d: %s", w.Code, w.Body.String())
	}

	var snap domain.JourneySnapshot
	if err := json.Unmarshal(w.Body.Bytes(), &snap); err != nil {
		t.Fatalf("failed to decode snapshot: %v", err)
	}
	if snap.Risk == nil || snap.LatestUpdate == nil {
		t.Fatalf("expected populated risk and update in snapshot")
	}

	// Submit real status update (+22m late) and verify risk escalates + alert fires
	statusBody, _ := json.Marshal(domain.StatusUpdateInput{
		DelayMinutes:    22,
		UpdateAvailable: true,
	})
	req = httptest.NewRequest(http.MethodPost, "/api/v1/journeys/sbc-jtj-mas/status", bytes.NewReader(statusBody))
	req.Header.Set("Content-Type", "application/json")
	w = httptest.NewRecorder()
	r.ServeHTTP(w, req)
	if w.Code != http.StatusOK {
		t.Fatalf("expected 200 on /status, got %d: %s", w.Code, w.Body.String())
	}

	var updatedSnap domain.JourneySnapshot
	if err := json.Unmarshal(w.Body.Bytes(), &updatedSnap); err != nil {
		t.Fatalf("failed to decode status snapshot: %v", err)
	}
	if updatedSnap.Risk.RiskLevel != domain.RiskHigh && updatedSnap.Risk.RiskLevel != domain.RiskCritical {
		t.Fatalf("expected high/critical risk with +22m delay, got %s", updatedSnap.Risk.RiskLevel)
	}
	if len(updatedSnap.Notifications) == 0 {
		t.Fatalf("expected alert notification recorded when crossing threshold")
	}

	// Update preferences (walking speed -> assisted, safety buffer -> 10m)
	prefsBody, _ := json.Marshal(domain.PassengerPreferences{
		WalkingSpeed:       domain.WalkingAssisted,
		NeedsAccessibility: true,
		SafetyBufferMin:    10,
	})
	req = httptest.NewRequest(http.MethodPut, "/api/v1/journeys/sbc-jtj-mas/preferences", bytes.NewReader(prefsBody))
	req.Header.Set("Content-Type", "application/json")
	w = httptest.NewRecorder()
	r.ServeHTTP(w, req)
	if w.Code != http.StatusOK {
		t.Fatalf("expected 200 on /preferences, got %d: %s", w.Code, w.Body.String())
	}

	// Create custom journey
	now := time.Now().UTC()
	createPayload := CreateJourneyRequest{
		Title:           "Custom Test Trip",
		InitialDelayMin: 5,
		Legs: []CreateLegRequest{
			{
				TrainNumber:        "12001",
				TrainName:          "Test Express 1",
				SourceCode:         "SBC",
				DestinationCode:    "JTJ",
				ScheduledDeparture: now.Add(-60 * time.Minute),
				ScheduledArrival:   now.Add(40 * time.Minute),
				Platform:           "1",
			},
			{
				TrainNumber:        "12002",
				TrainName:          "Test Express 2",
				SourceCode:         "JTJ",
				DestinationCode:    "MAS",
				ScheduledDeparture: now.Add(70 * time.Minute),
				ScheduledArrival:   now.Add(220 * time.Minute),
				Platform:           "5",
			},
		},
	}
	body, _ := json.Marshal(createPayload)
	req = httptest.NewRequest(http.MethodPost, "/api/v1/journeys", bytes.NewReader(body))
	req.Header.Set("Content-Type", "application/json")
	w = httptest.NewRecorder()
	r.ServeHTTP(w, req)
	if w.Code != http.StatusCreated {
		t.Fatalf("expected 201 on create journey, got %d: %s", w.Code, w.Body.String())
	}

	// Save & retrieve custom station platform layout
	layoutPayload := domain.StationLayout{
		StationCode:  "KPD",
		StationName:  "Katpadi Junction",
		CanvasWidth:  720,
		CanvasHeight: 380,
		Blocks: []domain.PlatformBlock{
			{ID: "p1", Kind: "platform", PlatformNumber: "1", X: 60, Y: 40, Width: 320, Height: 44},
			{ID: "p3", Kind: "platform", PlatformNumber: "3", X: 60, Y: 200, Width: 320, Height: 44},
		},
	}
	lBody, _ := json.Marshal(layoutPayload)
	req = httptest.NewRequest(http.MethodPut, "/api/v1/stations/KPD/layout", bytes.NewReader(lBody))
	req.Header.Set("Content-Type", "application/json")
	w = httptest.NewRecorder()
	r.ServeHTTP(w, req)
	if w.Code != http.StatusOK {
		t.Fatalf("expected 200 on PUT layout, got %d: %s", w.Code, w.Body.String())
	}

	req = httptest.NewRequest(http.MethodGet, "/api/v1/stations/KPD/layout", nil)
	w = httptest.NewRecorder()
	r.ServeHTTP(w, req)
	if w.Code != http.StatusOK {
		t.Fatalf("expected 200 on GET layout, got %d: %s", w.Code, w.Body.String())
	}

	// Submit accuracy feedback ("Yes" and "No" with comment)
	fbYes, _ := json.Marshal(domain.LayoutFeedbackInput{Accurate: true})
	req = httptest.NewRequest(http.MethodPost, "/api/v1/stations/KPD/layout/feedback", bytes.NewReader(fbYes))
	req.Header.Set("Content-Type", "application/json")
	w = httptest.NewRecorder()
	r.ServeHTTP(w, req)
	if w.Code != http.StatusOK {
		t.Fatalf("expected 200 on layout feedback, got %d: %s", w.Code, w.Body.String())
	}
	var fbLayout domain.StationLayout
	if err := json.Unmarshal(w.Body.Bytes(), &fbLayout); err != nil {
		t.Fatalf("failed to decode feedback layout: %v", err)
	}
	if fbLayout.ConfirmedCount != 1 || fbLayout.IncorrectCount != 0 {
		t.Fatalf("expected confirmed=1 incorrect=0, got %+v", fbLayout)
	}

	fbNo, _ := json.Marshal(domain.LayoutFeedbackInput{Accurate: false, Comment: "PF 3 is farther south"})
	req = httptest.NewRequest(http.MethodPost, "/api/v1/stations/KPD/layout/feedback", bytes.NewReader(fbNo))
	req.Header.Set("Content-Type", "application/json")
	w = httptest.NewRecorder()
	r.ServeHTTP(w, req)
	if w.Code != http.StatusOK {
		t.Fatalf("expected 200 on layout feedback no, got %d: %s", w.Code, w.Body.String())
	}
	if err := json.Unmarshal(w.Body.Bytes(), &fbLayout); err != nil {
		t.Fatalf("failed to decode feedback layout: %v", err)
	}
	if fbLayout.IncorrectCount != 1 || len(fbLayout.FeedbackNotes) != 1 {
		t.Fatalf("expected incorrect=1 and 1 note, got %+v", fbLayout)
	}
}
