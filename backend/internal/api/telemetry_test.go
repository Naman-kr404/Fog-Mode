package api

import (
	"bytes"
	"compress/gzip"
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

func TestIngestGzipTelemetryBatchAndList(t *testing.T) {
	store := memory.NewStore()
	c := cache.NewMemoryCache()
	engine := risk.NewEngine()
	notifier := service.NewNotificationService(store)
	ntesSvc := service.NewNTESService(ntes.NewClient())
	js := service.NewJourneyService(store, store, store, c, engine, notifier)
	h := NewHandler(js, notifier, ntesSvc, "memory").WithTelemetry(store, "dynamodb:station_telemetry")
	r := NewRouter(h, "*", zap.NewNop())

	now := time.Now().UTC().Truncate(time.Second)
	alt := 915.2
	press := 912.4
	samples := make([]domain.TelemetrySample, 60)
	for i := range samples {
		samples[i] = domain.TelemetrySample{
			RecordedAt:       now.Add(time.Duration(i) * time.Second),
			Latitude:         12.9781,
			Longitude:        77.5714,
			GpsAltitudeM:     &alt,
			BarometerPresent: true,
			PressureHpa:      &press,
			BaroAltitudeM:    &alt,
		}
	}

	rawJSON, _ := json.Marshal(TelemetryBatchRequest{
		StationCode: "SBC",
		SessionID:   "phone-abc",
		Samples:     samples,
	})

	var gzBuf bytes.Buffer
	gw := gzip.NewWriter(&gzBuf)
	if _, err := gw.Write(rawJSON); err != nil {
		t.Fatalf("gzip write: %v", err)
	}
	if err := gw.Close(); err != nil {
		t.Fatalf("gzip close: %v", err)
	}

	req := httptest.NewRequest(http.MethodPost, "/api/v1/telemetry/batch", &gzBuf)
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("Content-Encoding", "gzip")
	w := httptest.NewRecorder()
	r.ServeHTTP(w, req)

	if w.Code != http.StatusCreated {
		t.Fatalf("expected 201 Created for gzip batch, got %d: %s", w.Code, w.Body.String())
	}

	var ack struct {
		Stored      bool   `json:"stored"`
		Table       string `json:"table"`
		StationCode string `json:"station_code"`
		SampleCount int    `json:"sample_count"`
		ExpiresAt   int64  `json:"expires_at"`
	}
	if err := json.Unmarshal(w.Body.Bytes(), &ack); err != nil {
		t.Fatalf("decode ack: %v", err)
	}
	if !ack.Stored || ack.StationCode != "SBC" || ack.SampleCount != 60 || ack.Table != "dynamodb:station_telemetry" {
		t.Fatalf("unexpected ack: %+v", ack)
	}

	// Verify GET /api/v1/stations/SBC/telemetry returns the stored 60-second chunk
	getReq := httptest.NewRequest(http.MethodGet, "/api/v1/stations/SBC/telemetry?date="+now.Format("2006-01-02"), nil)
	getW := httptest.NewRecorder()
	r.ServeHTTP(getW, getReq)
	if getW.Code != http.StatusOK {
		t.Fatalf("expected 200 on list telemetry, got %d: %s", getW.Code, getW.Body.String())
	}

	var listResp struct {
		StationCode string                         `json:"station_code"`
		Chunks      []domain.StationTelemetryChunk `json:"chunks"`
	}
	if err := json.Unmarshal(getW.Body.Bytes(), &listResp); err != nil {
		t.Fatalf("decode listResp: %v", err)
	}
	if len(listResp.Chunks) != 1 || len(listResp.Chunks[0].Samples) != 60 {
		t.Fatalf("expected 1 chunk with 60 samples, got %+v", listResp.Chunks)
	}
}
