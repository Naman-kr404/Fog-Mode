package service

import (
	"context"
	"fmt"
	"math"
	"sync"
	"time"

	"fogmode/internal/domain"
	"fogmode/internal/risk"
	"github.com/google/uuid"
)

// StreamEvent represents a live SSE payload broadcast to subscribed clients.
type StreamEvent struct {
	Type      string      `json:"type"` // "snapshot", "alert", "heartbeat"
	JourneyID string      `json:"journey_id,omitempty"`
	Payload   interface{} `json:"payload"`
	Timestamp time.Time   `json:"timestamp"`
}

// NotificationService manages SSE client subscriptions and alert delivery.
type NotificationService struct {
	repo        domain.RiskRepository
	mu          sync.RWMutex
	subscribers map[chan StreamEvent]string
}

// NewNotificationService creates a NotificationService backed by RiskRepository.
func NewNotificationService(repo domain.RiskRepository) *NotificationService {
	return &NotificationService{
		repo:        repo,
		subscribers: make(map[chan StreamEvent]string),
	}
}

// Subscribe registers an SSE listener for either a single journeyID or all journeys ("").
func (s *NotificationService) Subscribe(journeyID string) (chan StreamEvent, func()) {
	ch := make(chan StreamEvent, 32)
	s.mu.Lock()
	s.subscribers[ch] = journeyID
	s.mu.Unlock()

	cleanup := func() {
		s.mu.Lock()
		if _, ok := s.subscribers[ch]; ok {
			delete(s.subscribers, ch)
			close(ch)
		}
		s.mu.Unlock()
	}
	return ch, cleanup
}

// BroadcastSnapshot sends an updated JourneySnapshot to matching SSE clients.
func (s *NotificationService) BroadcastSnapshot(snapshot domain.JourneySnapshot) {
	s.broadcast(StreamEvent{
		Type:      "snapshot",
		JourneyID: snapshot.Journey.ID,
		Payload:   snapshot,
		Timestamp: time.Now().UTC(),
	})
}

// DispatchAlert formats, persists, and streams a connection-risk alert notification.
func (s *NotificationService) DispatchAlert(
	ctx context.Context,
	journey domain.Journey,
	assessment domain.RiskAssessment,
	decision risk.HysteresisDecision,
) (domain.AlertNotification, error) {
	leg1 := journey.Legs[0]
	leg2 := journey.Legs[1]

	pct := int(math.Round(assessment.MissProbability * 100))
	title := assessment.RiskLabel

	var msg string
	if decision.EffectiveAlertLevel == domain.RiskLow {
		msg = fmt.Sprintf(
			"Connection recovered for %s (%s). Delay is %d min; margin is +%0.1f min to catch %s from Platform %s.",
			leg1.TrainNumber, leg1.TrainName, assessment.FirstTrainDelayMin,
			assessment.ConnectionMarginMin, leg2.TrainNumber, assessment.Transfer.ToPlatform,
		)
	} else {
		msg = fmt.Sprintf(
			"%s (%s) is %d min late. %s departs at %s from Platform %s. Est. transfer: %.0f min (+%.0f min buffer). Miss risk: %d%%.",
			leg1.TrainNumber, leg1.TrainName, assessment.FirstTrainDelayMin,
			leg2.TrainNumber, leg2.ScheduledDeparture.Format("15:04"), assessment.Transfer.ToPlatform,
			assessment.Transfer.AdjustedTransferMin, assessment.Transfer.SafetyBufferMinutes, pct,
		)
	}

	notif := domain.AlertNotification{
		ID:              uuid.NewString(),
		JourneyID:       journey.ID,
		RiskLevel:       decision.EffectiveAlertLevel,
		Title:           title,
		Message:         msg,
		MissProbability: assessment.MissProbability,
		MarginMinutes:   assessment.ConnectionMarginMin,
		HysteresisNote:  decision.Reason,
		SentAt:          time.Now().UTC(),
	}

	if err := s.repo.SaveNotification(ctx, notif); err != nil {
		return domain.AlertNotification{}, err
	}

	s.broadcast(StreamEvent{
		Type:      "alert",
		JourneyID: journey.ID,
		Payload:   notif,
		Timestamp: notif.SentAt,
	})

	return notif, nil
}

func (s *NotificationService) broadcast(ev StreamEvent) {
	s.mu.RLock()
	defer s.mu.RUnlock()
	for ch, filterID := range s.subscribers {
		if filterID != "" && filterID != ev.JourneyID {
			continue
		}
		select {
		case ch <- ev:
		default:
		}
	}
}
