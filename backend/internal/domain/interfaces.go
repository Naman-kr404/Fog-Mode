package domain

import "context"

// JourneyRepository persists journeys and their constituent legs.
type JourneyRepository interface {
	Create(ctx context.Context, journey Journey) (Journey, error)
	GetByID(ctx context.Context, id string) (Journey, error)
	List(ctx context.Context) ([]Journey, error)
	Update(ctx context.Context, journey Journey) (Journey, error)
	Delete(ctx context.Context, id string) error
}

// StationLayoutStore persists user-created station platform layouts.
type StationLayoutStore interface {
	ListStationLayouts(ctx context.Context) ([]StationLayout, error)
	GetStationLayout(ctx context.Context, stationCode string) (StationLayout, bool, error)
	SaveStationLayout(ctx context.Context, layout StationLayout) (StationLayout, error)
}

// StationRepository provides station metadata and platform transfer layouts.
type StationRepository interface {
	ListStations(ctx context.Context) ([]Station, error)
	GetStationByCode(ctx context.Context, code string) (Station, error)
	GetPlatformTransfer(ctx context.Context, stationCode, fromPlatform, toPlatform string) (PlatformTransfer, bool, error)
	StationLayoutStore
}

// RiskRepository stores historical risk evaluations, train updates, and alerts.
type RiskRepository interface {
	SaveTrainUpdate(ctx context.Context, journeyID string, update TrainStatusUpdate) error
	GetLatestTrainUpdate(ctx context.Context, journeyID string) (*TrainStatusUpdate, error)
	SaveRiskAssessment(ctx context.Context, assessment RiskAssessment) error
	GetLatestRiskAssessment(ctx context.Context, journeyID string) (*RiskAssessment, error)
	SaveNotification(ctx context.Context, notification AlertNotification) error
	ListNotifications(ctx context.Context, journeyID string) ([]AlertNotification, error)
}

// StatusCache caches live train status and risk snapshots (Redis or in-memory).
type StatusCache interface {
	SetTrainUpdate(ctx context.Context, journeyID string, update TrainStatusUpdate) error
	GetTrainUpdate(ctx context.Context, journeyID string) (*TrainStatusUpdate, bool, error)
	SetRiskAssessment(ctx context.Context, journeyID string, assessment RiskAssessment) error
	GetRiskAssessment(ctx context.Context, journeyID string) (*RiskAssessment, bool, error)
}

// TelemetryStore persists batched station crowdsourcing telemetry chunks with automatic retention expiry.
type TelemetryStore interface {
	SaveTelemetryChunk(ctx context.Context, chunk StationTelemetryChunk) (StationTelemetryChunk, error)
	ListStationTelemetry(ctx context.Context, stationCode, date string, limit int) ([]StationTelemetryChunk, error)
}

// NavigationLayoutStore reads (and in tests stores) crowdsourced ML station navigation graphs.
type NavigationLayoutStore interface {
	GetNavigationLayout(ctx context.Context, stationID string) (StationNavigationLayout, bool, error)
}
