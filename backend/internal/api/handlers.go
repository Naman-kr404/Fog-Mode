package api

import (
	"compress/gzip"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"strconv"
	"strings"
	"time"

	"fogmode/internal/domain"
	"fogmode/internal/repository/memory"
	"fogmode/internal/service"
	"github.com/gin-gonic/gin"
)

// Handler exposes HTTP REST and SSE endpoints for Fog Mode.
type Handler struct {
	journeys         *service.JourneyService
	notifier         *service.NotificationService
	ntes             *service.NTESService
	layoutStorage    string
	telemetry        domain.TelemetryStore
	telemetryStorage string
	navLayouts          domain.NavigationLayoutStore
	navStorage          string
	crowdsourcedMaps    domain.StationLayoutStore
	crowdsourcedStorage string
}

// NewHandler creates an API Handler.
func NewHandler(journeys *service.JourneyService, notifier *service.NotificationService, ntesSvc *service.NTESService, layoutStorage string) *Handler {
	if layoutStorage == "" {
		layoutStorage = "memory"
	}
	return &Handler{
		journeys:      journeys,
		notifier:      notifier,
		ntes:          ntesSvc,
		layoutStorage: layoutStorage,
	}
}

// WithTelemetry attaches a dedicated TelemetryStore (such as DynamoDB) to the handler.
func (h *Handler) WithTelemetry(store domain.TelemetryStore, storageLabel string) *Handler {
	h.telemetry = store
	h.telemetryStorage = storageLabel
	return h
}

// WithNavigationLayouts attaches the station_layouts store for ML-derived route guidance.
func (h *Handler) WithNavigationLayouts(store domain.NavigationLayoutStore, storageLabel string) *Handler {
	h.navLayouts = store
	h.navStorage = storageLabel
	return h
}

// WithCrowdsourcedMaps attaches the crowdsourced_map store (station_map schema + GPS coords).
func (h *Handler) WithCrowdsourcedMaps(store domain.StationLayoutStore, storageLabel string) *Handler {
	h.crowdsourcedMaps = store
	h.crowdsourcedStorage = storageLabel
	return h
}

func (h *Handler) Health(c *gin.Context) {
	resp := gin.H{
		"status":         "ok",
		"service":        "fogmode-backend",
		"layout_storage": h.layoutStorage,
		"time":           time.Now().UTC(),
	}
	if h.telemetryStorage != "" {
		resp["telemetry_storage"] = h.telemetryStorage
	}
	if h.navStorage != "" {
		resp["nav_storage"] = h.navStorage
	}
	if h.crowdsourcedStorage != "" {
		resp["crowdsourced_map_storage"] = h.crowdsourcedStorage
	}
	c.JSON(http.StatusOK, resp)
}

func (h *Handler) ListStations(c *gin.Context) {
	stations, err := h.journeys.ListStations(c.Request.Context())
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": err.Error()})
		return
	}
	c.JSON(http.StatusOK, gin.H{"stations": stations})
}

func (h *Handler) ListStationLayouts(c *gin.Context) {
	layouts, err := h.journeys.ListStationLayouts(c.Request.Context())
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": err.Error()})
		return
	}
	c.JSON(http.StatusOK, gin.H{"layouts": layouts})
}

func (h *Handler) GetStationLayout(c *gin.Context) {
	code := c.Param("code")
	layout, ok, err := h.journeys.GetStationLayout(c.Request.Context(), code)
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": err.Error()})
		return
	}
	if !ok {
		c.JSON(http.StatusNotFound, gin.H{"error": "station layout not found"})
		return
	}
	c.JSON(http.StatusOK, layout)
}

func (h *Handler) SaveStationLayout(c *gin.Context) {
	code := c.Param("code")
	var layout domain.StationLayout
	if err := c.ShouldBindJSON(&layout); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": err.Error()})
		return
	}
	layout.StationCode = code
	saved, err := h.journeys.SaveStationLayout(c.Request.Context(), layout)
	if err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": err.Error()})
		return
	}
	c.JSON(http.StatusOK, saved)
}

func (h *Handler) SubmitLayoutFeedback(c *gin.Context) {
	code := c.Param("code")
	var input domain.LayoutFeedbackInput
	if err := c.ShouldBindJSON(&input); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": err.Error()})
		return
	}
	saved, found, err := h.journeys.SubmitLayoutFeedback(c.Request.Context(), code, input)
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": err.Error()})
		return
	}
	if !found {
		c.JSON(http.StatusNotFound, gin.H{"error": "station layout not found"})
		return
	}
	c.JSON(http.StatusOK, saved)
}

func (h *Handler) IngestTelemetryBatch(c *gin.Context) {
	if h.telemetry == nil {
		c.JSON(http.StatusServiceUnavailable, gin.H{"error": "telemetry store is not configured"})
		return
	}

	var reader io.Reader = io.LimitReader(c.Request.Body, 2<<20)
	if strings.EqualFold(strings.TrimSpace(c.GetHeader("Content-Encoding")), "gzip") {
		gz, err := gzip.NewReader(reader)
		if err != nil {
			c.JSON(http.StatusBadRequest, gin.H{"error": "invalid gzip telemetry payload"})
			return
		}
		defer func() { _ = gz.Close() }()
		reader = io.LimitReader(gz, 4<<20)
	}

	var req TelemetryBatchRequest
	if err := json.NewDecoder(reader).Decode(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": "invalid telemetry JSON payload: " + err.Error()})
		return
	}

	saved, err := h.telemetry.SaveTelemetryChunk(c.Request.Context(), domain.StationTelemetryChunk{
		StationCode:       req.StationCode,
		SessionID:         req.SessionID,
		AnonymousUserID:   req.AnonymousUserID,
		TrainNumber:       req.TrainNumber,
		PlatformScheduled: req.PlatformScheduled,
		Direction:         req.Direction,
		ChunkStart:        req.ChunkStart,
		ChunkEnd:          req.ChunkEnd,
		Samples:           req.Samples,
	})
	if err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": err.Error()})
		return
	}

	c.JSON(http.StatusCreated, gin.H{
		"stored":       true,
		"table":        h.telemetryStorage,
		"station_code": saved.StationCode,
		"chunk_id":     saved.ChunkID,
		"sample_count": saved.SampleCount,
		"expires_at":   saved.ExpiresAt,
	})
}

func (h *Handler) ListStationTelemetry(c *gin.Context) {
	if h.telemetry == nil {
		c.JSON(http.StatusServiceUnavailable, gin.H{"error": "telemetry store is not configured"})
		return
	}
	code := c.Param("code")
	date := c.Query("date")
	limit, _ := strconv.Atoi(c.Query("limit"))

	chunks, err := h.telemetry.ListStationTelemetry(c.Request.Context(), code, date, limit)
	if err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": err.Error()})
		return
	}
	c.JSON(http.StatusOK, gin.H{
		"station_code": strings.ToUpper(strings.TrimSpace(code)),
		"chunks":       chunks,
	})
}

func (h *Handler) GetNavigationLayout(c *gin.Context) {
	if h.navLayouts == nil {
		c.JSON(http.StatusServiceUnavailable, gin.H{"error": "navigation layout store is not configured"})
		return
	}
	code := strings.ToUpper(strings.TrimSpace(c.Param("code")))
	layout, found, err := h.navLayouts.GetNavigationLayout(c.Request.Context(), code)
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": err.Error()})
		return
	}
	if !found {
		c.JSON(http.StatusNotFound, gin.H{"error": "crowdsourced station navigation graph not available yet"})
		return
	}

	targetPlatform := strings.TrimSpace(c.Query("platform"))
	fromPlatform := strings.TrimSpace(c.Query("from_platform"))
	if targetPlatform != "" {
		layout.RouteSteps = domain.ComputeNavigationRoute(layout, targetPlatform, fromPlatform)
	}
	c.JSON(http.StatusOK, layout)
}

func (h *Handler) ListCrowdsourcedMaps(c *gin.Context) {
	if h.crowdsourcedMaps == nil {
		c.JSON(http.StatusServiceUnavailable, gin.H{"error": "crowdsourced map store is not configured"})
		return
	}
	items, err := h.crowdsourcedMaps.ListStationLayouts(c.Request.Context())
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": err.Error()})
		return
	}
	c.JSON(http.StatusOK, gin.H{"maps": items})
}

func (h *Handler) GetCrowdsourcedMap(c *gin.Context) {
	if h.crowdsourcedMaps == nil {
		c.JSON(http.StatusServiceUnavailable, gin.H{"error": "crowdsourced map store is not configured"})
		return
	}
	code := strings.ToUpper(strings.TrimSpace(c.Param("code")))
	item, found, err := h.crowdsourcedMaps.GetStationLayout(c.Request.Context(), code)
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": err.Error()})
		return
	}
	if !found {
		c.JSON(http.StatusNotFound, gin.H{"error": "crowdsourced station map not generated yet"})
		return
	}
	c.JSON(http.StatusOK, item)
}

func (h *Handler) GetCombinedMap(c *gin.Context) {
	code := strings.ToUpper(strings.TrimSpace(c.Param("code")))
	manual, hasManual, err := h.journeys.GetStationLayout(c.Request.Context(), code)
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": err.Error()})
		return
	}

	var csPtr *domain.StationLayout
	if h.crowdsourcedMaps != nil {
		cs, hasCS, csErr := h.crowdsourcedMaps.GetStationLayout(c.Request.Context(), code)
		if csErr != nil {
			c.JSON(http.StatusInternalServerError, gin.H{"error": csErr.Error()})
			return
		}
		if hasCS {
			csPtr = &cs
		}
	}

	var manualPtr *domain.StationLayout
	if hasManual {
		manualPtr = &manual
	}

	combined, ok := domain.CombineStationMaps(manualPtr, csPtr)
	if !ok {
		c.JSON(http.StatusNotFound, gin.H{"error": "station map not found"})
		return
	}
	c.JSON(http.StatusOK, combined)
}

func (h *Handler) ListJourneys(c *gin.Context) {
	journeys, err := h.journeys.ListJourneys(c.Request.Context())
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": err.Error()})
		return
	}
	c.JSON(http.StatusOK, gin.H{"journeys": journeys})
}

func (h *Handler) CreateJourney(c *gin.Context) {
	var req CreateJourneyRequest
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": err.Error()})
		return
	}

	snap, err := h.journeys.CreateJourney(c.Request.Context(), req.toDomain(), req.InitialDelayMin)
	if err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": err.Error()})
		return
	}
	c.JSON(http.StatusCreated, snap)
}

func (h *Handler) GetJourneySnapshot(c *gin.Context) {
	id := c.Param("id")
	snap, err := h.journeys.GetSnapshot(c.Request.Context(), id)
	if err != nil {
		if errors.Is(err, memory.ErrNotFound) {
			c.JSON(http.StatusNotFound, gin.H{"error": "journey not found"})
			return
		}
		c.JSON(http.StatusInternalServerError, gin.H{"error": err.Error()})
		return
	}
	c.JSON(http.StatusOK, snap)
}

func (h *Handler) DeleteJourney(c *gin.Context) {
	id := c.Param("id")
	if err := h.journeys.DeleteJourney(c.Request.Context(), id); err != nil {
		if errors.Is(err, memory.ErrNotFound) {
			c.JSON(http.StatusNotFound, gin.H{"error": "journey not found"})
			return
		}
		c.JSON(http.StatusInternalServerError, gin.H{"error": err.Error()})
		return
	}
	c.Status(http.StatusNoContent)
}

func (h *Handler) SubmitStatusUpdate(c *gin.Context) {
	id := c.Param("id")
	var input domain.StatusUpdateInput
	if err := c.ShouldBindJSON(&input); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": err.Error()})
		return
	}
	snap, err := h.journeys.SubmitStatusUpdate(c.Request.Context(), id, input)
	if err != nil {
		if errors.Is(err, memory.ErrNotFound) {
			c.JSON(http.StatusNotFound, gin.H{"error": "journey not found"})
			return
		}
		c.JSON(http.StatusInternalServerError, gin.H{"error": err.Error()})
		return
	}
	c.JSON(http.StatusOK, snap)
}

func (h *Handler) UpdatePreferences(c *gin.Context) {
	id := c.Param("id")
	var prefs domain.PassengerPreferences
	if err := c.ShouldBindJSON(&prefs); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": err.Error()})
		return
	}
	snap, err := h.journeys.UpdatePreferences(c.Request.Context(), id, prefs)
	if err != nil {
		if errors.Is(err, memory.ErrNotFound) {
			c.JSON(http.StatusNotFound, gin.H{"error": "journey not found"})
			return
		}
		c.JSON(http.StatusInternalServerError, gin.H{"error": err.Error()})
		return
	}
	c.JSON(http.StatusOK, snap)
}

func (h *Handler) LookupTrain(c *gin.Context) {
	trainNo := c.Query("trainNo")
	date := c.Query("date")
	if trainNo == "" || date == "" {
		c.JSON(http.StatusBadRequest, gin.H{"error": "trainNo and date query parameters are required"})
		return
	}
	details, err := h.ntes.LookupTrain(c.Request.Context(), trainNo, date)
	if err != nil {
		c.JSON(http.StatusBadGateway, gin.H{"error": err.Error()})
		return
	}
	c.JSON(http.StatusOK, details)
}

func (h *Handler) LookupConnection(c *gin.Context) {
	var req ConnectionLookupRequest
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": err.Error()})
		return
	}
	res, err := h.ntes.LookupConnection(c.Request.Context(), req.Train1Number, req.Train1Date, req.Train2Number, req.Train2Date)
	if err != nil {
		c.JSON(http.StatusBadGateway, gin.H{"error": err.Error()})
		return
	}
	c.JSON(http.StatusOK, res)
}

func (h *Handler) RefreshJourneyNTES(c *gin.Context) {
	id := c.Param("id")
	snap, err := h.ntes.RefreshJourneyFromNTES(c.Request.Context(), h.journeys, id)
	if err != nil {
		if errors.Is(err, memory.ErrNotFound) {
			c.JSON(http.StatusNotFound, gin.H{"error": "journey not found"})
			return
		}
		c.JSON(http.StatusBadGateway, gin.H{"error": err.Error()})
		return
	}
	c.JSON(http.StatusOK, snap)
}

func (h *Handler) FindAlternateTrains(c *gin.Context) {
	id := c.Param("id")
	res, err := h.ntes.FindAlternativesFromNTES(c.Request.Context(), h.journeys, id)
	if err != nil {
		if errors.Is(err, memory.ErrNotFound) {
			c.JSON(http.StatusNotFound, gin.H{"error": "journey not found"})
			return
		}
		c.JSON(http.StatusBadGateway, gin.H{"error": err.Error()})
		return
	}
	c.JSON(http.StatusOK, res)
}

// StreamEvents streams live snapshots and hysteresis alerts over Server-Sent Events (SSE).
func (h *Handler) StreamEvents(c *gin.Context) {
	journeyID := c.Param("id")

	c.Writer.Header().Set("Content-Type", "text/event-stream")
	c.Writer.Header().Set("Cache-Control", "no-cache")
	c.Writer.Header().Set("Connection", "keep-alive")
	c.Writer.Header().Set("X-Accel-Buffering", "no")

	ch, cleanup := h.notifier.Subscribe(journeyID)
	defer cleanup()

	if journeyID != "" {
		if snap, err := h.journeys.GetSnapshot(c.Request.Context(), journeyID); err == nil {
			initial := service.StreamEvent{
				Type:      "snapshot",
				JourneyID: journeyID,
				Payload:   snap,
				Timestamp: time.Now().UTC(),
			}
			writeSSE(c.Writer, initial)
			c.Writer.Flush()
		}
	}

	heartbeat := time.NewTicker(15 * time.Second)
	defer heartbeat.Stop()

	c.Stream(func(w io.Writer) bool {
		select {
		case <-c.Request.Context().Done():
			return false
		case ev, ok := <-ch:
			if !ok {
				return false
			}
			writeSSE(w, ev)
			return true
		case t := <-heartbeat.C:
			writeSSE(w, service.StreamEvent{
				Type:      "heartbeat",
				JourneyID: journeyID,
				Timestamp: t.UTC(),
			})
			return true
		}
	})
}

func writeSSE(w io.Writer, ev service.StreamEvent) {
	data, err := json.Marshal(ev)
	if err != nil {
		return
	}
	_, _ = w.Write([]byte("event: " + ev.Type + "\n"))
	_, _ = w.Write([]byte("data: "))
	_, _ = w.Write(data)
	_, _ = w.Write([]byte("\n\n"))
}
