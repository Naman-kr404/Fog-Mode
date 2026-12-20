package cache

import (
	"context"
	"encoding/json"
	"errors"
	"time"

	"fogmode/internal/domain"
	"github.com/redis/go-redis/v9"
)

// RedisCache implements StatusCache using Redis JSON serialization with short TTLs.
type RedisCache struct {
	client *redis.Client
	ttl    time.Duration
}

// NewRedisCache wraps a go-redis client.
func NewRedisCache(client *redis.Client) *RedisCache {
	return &RedisCache{
		client: client,
		ttl:    24 * time.Hour,
	}
}

func (c *RedisCache) SetTrainUpdate(ctx context.Context, journeyID string, update domain.TrainStatusUpdate) error {
	raw, err := json.Marshal(update)
	if err != nil {
		return err
	}
	return c.client.Set(ctx, "fogmode:update:"+journeyID, raw, c.ttl).Err()
}

func (c *RedisCache) GetTrainUpdate(ctx context.Context, journeyID string) (*domain.TrainStatusUpdate, bool, error) {
	raw, err := c.client.Get(ctx, "fogmode:update:"+journeyID).Bytes()
	if errors.Is(err, redis.Nil) {
		return nil, false, nil
	}
	if err != nil {
		return nil, false, err
	}
	var u domain.TrainStatusUpdate
	if err := json.Unmarshal(raw, &u); err != nil {
		return nil, false, err
	}
	return &u, true, nil
}

func (c *RedisCache) SetRiskAssessment(ctx context.Context, journeyID string, assessment domain.RiskAssessment) error {
	raw, err := json.Marshal(assessment)
	if err != nil {
		return err
	}
	return c.client.Set(ctx, "fogmode:risk:"+journeyID, raw, c.ttl).Err()
}

func (c *RedisCache) GetRiskAssessment(ctx context.Context, journeyID string) (*domain.RiskAssessment, bool, error) {
	raw, err := c.client.Get(ctx, "fogmode:risk:"+journeyID).Bytes()
	if errors.Is(err, redis.Nil) {
		return nil, false, nil
	}
	if err != nil {
		return nil, false, err
	}
	var a domain.RiskAssessment
	if err := json.Unmarshal(raw, &a); err != nil {
		return nil, false, err
	}
	return &a, true, nil
}
