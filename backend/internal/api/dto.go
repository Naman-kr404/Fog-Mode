package api

import (
	"time"

	"fogmode/internal/domain"
)

// CreateJourneyRequest defines the validated payload to create a two-leg connecting journey.
type CreateJourneyRequest struct {
	Title           string                      `json:"title"`
	InitialDelayMin int                         `json:"initial_delay_minutes"`
	Preferences     domain.PassengerPreferences `json:"preferences"`
	Legs            []CreateLegRequest          `json:"legs" binding:"required,min=2"`
}

// CreateLegRequest represents a single train leg submitted by the frontend.
type CreateLegRequest struct {
	TrainNumber        string    `json:"train_number" binding:"required"`
	TrainName          string    `json:"train_name" binding:"required"`
	JourneyDate        string    `json:"journey_date"`
	SourceCode         string    `json:"source_code" binding:"required"`
	SourceName         string    `json:"source_name"`
	DestinationCode    string    `json:"destination_code" binding:"required"`
	DestinationName    string    `json:"destination_name"`
	ScheduledDeparture time.Time `json:"scheduled_departure" binding:"required"`
	ScheduledArrival   time.Time `json:"scheduled_arrival" binding:"required"`
	Platform           string    `json:"platform"`
}

// ConnectionLookupRequest requests NTES schedule and running status for two trains.
type ConnectionLookupRequest struct {
	Train1Number string `json:"train1_number" binding:"required"`
	Train1Date   string `json:"train1_date" binding:"required"`
	Train2Number string `json:"train2_number" binding:"required"`
	Train2Date   string `json:"train2_date" binding:"required"`
}

// TelemetryBatchRequest carries a 30-60s chunk of 1Hz station telemetry from mobile clients.
type TelemetryBatchRequest struct {
	StationCode       string                   `json:"station_code"`
	SessionID         string                   `json:"session_id"`
	AnonymousUserID   string                   `json:"anonymous_user_id"`
	TrainNumber       string                   `json:"train_number"`
	PlatformScheduled string                   `json:"platform_scheduled"`
	Direction         string                   `json:"direction"`
	ChunkStart        time.Time                `json:"chunk_start"`
	ChunkEnd          time.Time                `json:"chunk_end"`
	Samples           []domain.TelemetrySample `json:"samples"`
}

func (r CreateJourneyRequest) toDomain() domain.Journey {
	legs := make([]domain.JourneyLeg, 0, len(r.Legs))
	for i, l := range r.Legs {
		srcName := l.SourceName
		if srcName == "" {
			srcName = l.SourceCode
		}
		dstName := l.DestinationName
		if dstName == "" {
			dstName = l.DestinationCode
		}
		legs = append(legs, domain.JourneyLeg{
			LegOrder:           i + 1,
			TrainNumber:        l.TrainNumber,
			TrainName:          l.TrainName,
			JourneyDate:        l.JourneyDate,
			SourceCode:         l.SourceCode,
			SourceName:         srcName,
			DestinationCode:    l.DestinationCode,
			DestinationName:    dstName,
			ScheduledDeparture: l.ScheduledDeparture.UTC(),
			ScheduledArrival:   l.ScheduledArrival.UTC(),
			Platform:           l.Platform,
		})
	}

	return domain.Journey{
		UserID:      "passenger",
		Title:       r.Title,
		Status:      domain.JourneyMonitoring,
		Preferences: r.Preferences,
		Legs:        legs,
	}
}
