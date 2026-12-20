package api

import (
	"net/http"
	"time"

	"github.com/gin-gonic/gin"
	"go.uber.org/zap"
)

// NewRouter configures Gin routes, CORS, recovery, and structured request logging.
func NewRouter(h *Handler, corsOrigin string, logger *zap.Logger) *gin.Engine {
	gin.SetMode(gin.ReleaseMode)
	r := gin.New()
	r.Use(gin.Recovery())
	r.Use(corsMiddleware(corsOrigin))
	r.Use(zapLoggerMiddleware(logger))

	r.GET("/health", h.Health)

	v1 := r.Group("/api/v1")
	{
		v1.GET("/stations", h.ListStations)
		v1.GET("/station-layouts", h.ListStationLayouts)
		v1.GET("/stations/:code/layout", h.GetStationLayout)
		v1.PUT("/stations/:code/layout", h.SaveStationLayout)
		v1.POST("/stations/:code/layout/feedback", h.SubmitLayoutFeedback)
		v1.POST("/telemetry/batch", h.IngestTelemetryBatch)
		v1.GET("/stations/:code/telemetry", h.ListStationTelemetry)
		v1.GET("/stations/:code/navigation", h.GetNavigationLayout)
		v1.GET("/crowdsourced-maps", h.ListCrowdsourcedMaps)
		v1.GET("/stations/:code/crowdsourced-map", h.GetCrowdsourcedMap)
		v1.GET("/stations/:code/combined-map", h.GetCombinedMap)
		v1.GET("/ntes/train", h.LookupTrain)
		v1.POST("/ntes/connection-lookup", h.LookupConnection)
		v1.GET("/journeys", h.ListJourneys)
		v1.POST("/journeys", h.CreateJourney)
		v1.GET("/journeys/:id", h.GetJourneySnapshot)
		v1.DELETE("/journeys/:id", h.DeleteJourney)
		v1.POST("/journeys/:id/status", h.SubmitStatusUpdate)
		v1.POST("/journeys/:id/refresh", h.RefreshJourneyNTES)
		v1.GET("/journeys/:id/alternatives", h.FindAlternateTrains)
		v1.PUT("/journeys/:id/preferences", h.UpdatePreferences)
		v1.GET("/journeys/:id/events", h.StreamEvents)
		v1.GET("/events", h.StreamEvents)
	}

	return r
}

func corsMiddleware(origin string) gin.HandlerFunc {
	if origin == "" {
		origin = "*"
	}
	return func(c *gin.Context) {
		c.Writer.Header().Set("Access-Control-Allow-Origin", origin)
		c.Writer.Header().Set("Access-Control-Allow-Methods", "GET, POST, PUT, DELETE, OPTIONS")
		c.Writer.Header().Set("Access-Control-Allow-Headers", "Content-Type, Content-Encoding, Authorization, Cache-Control")
		if c.Request.Method == http.MethodOptions {
			c.AbortWithStatus(http.StatusNoContent)
			return
		}
		c.Next()
	}
}

func zapLoggerMiddleware(logger *zap.Logger) gin.HandlerFunc {
	return func(c *gin.Context) {
		start := time.Now()
		path := c.Request.URL.Path
		c.Next()
		logger.Debug("http request",
			zap.String("method", c.Request.Method),
			zap.String("path", path),
			zap.Int("status", c.Writer.Status()),
			zap.Duration("latency", time.Since(start)),
		)
	}
}
