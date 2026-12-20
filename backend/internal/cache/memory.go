package cache

import (
	"context"
	"sync"

	"fogmode/internal/domain"
)

// MemoryCache implements StatusCache in-process for fast local runs without Redis.
type MemoryCache struct {
	mu          sync.RWMutex
	updates     map[string]domain.TrainStatusUpdate
	assessments map[string]domain.RiskAssessment
}

// NewMemoryCache creates an in-memory status cache.
func NewMemoryCache() *MemoryCache {
	return &MemoryCache{
		updates:     make(map[string]domain.TrainStatusUpdate),
		assessments: make(map[string]domain.RiskAssessment),
	}
}

func (c *MemoryCache) SetTrainUpdate(_ context.Context, journeyID string, update domain.TrainStatusUpdate) error {
	c.mu.Lock()
	defer c.mu.Unlock()
	c.updates[journeyID] = update
	return nil
}

func (c *MemoryCache) GetTrainUpdate(_ context.Context, journeyID string) (*domain.TrainStatusUpdate, bool, error) {
	c.mu.RLock()
	defer c.mu.RUnlock()
	u, ok := c.updates[journeyID]
	if !ok {
		return nil, false, nil
	}
	cp := u
	return &cp, true, nil
}

func (c *MemoryCache) SetRiskAssessment(_ context.Context, journeyID string, assessment domain.RiskAssessment) error {
	c.mu.Lock()
	defer c.mu.Unlock()
	c.assessments[journeyID] = assessment
	return nil
}

func (c *MemoryCache) GetRiskAssessment(_ context.Context, journeyID string) (*domain.RiskAssessment, bool, error) {
	c.mu.RLock()
	defer c.mu.RUnlock()
	a, ok := c.assessments[journeyID]
	if !ok {
		return nil, false, nil
	}
	cp := a
	return &cp, true, nil
}
