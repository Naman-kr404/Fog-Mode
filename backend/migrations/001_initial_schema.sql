-- Fog Mode PostgreSQL Initial Schema
-- Supports multi-leg connecting journeys, station platform transfer matrices,
-- live train status observations, risk assessments, and hysteresis-gated alerts.

CREATE TABLE IF NOT EXISTS users (
    id UUID PRIMARY KEY,
    name TEXT NOT NULL,
    email TEXT NOT NULL UNIQUE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS stations (
    id UUID PRIMARY KEY,
    code VARCHAR(16) NOT NULL UNIQUE,
    name TEXT NOT NULL,
    latitude DOUBLE PRECISION NOT NULL,
    longitude DOUBLE PRECISION NOT NULL,
    platform_count INT NOT NULL DEFAULT 4,
    has_footbridge BOOLEAN NOT NULL DEFAULT TRUE,
    has_underpass BOOLEAN NOT NULL DEFAULT FALSE
);

CREATE TABLE IF NOT EXISTS journeys (
    id UUID PRIMARY KEY,
    user_id UUID REFERENCES users(id) ON DELETE SET NULL,
    title TEXT NOT NULL,
    status VARCHAR(32) NOT NULL DEFAULT 'monitoring',
    walking_speed VARCHAR(32) NOT NULL DEFAULT 'normal',
    has_heavy_luggage BOOLEAN NOT NULL DEFAULT FALSE,
    needs_accessibility BOOLEAN NOT NULL DEFAULT FALSE,
    safety_buffer_minutes INT NOT NULL DEFAULT 5,
    active_alert_level VARCHAR(32) NOT NULL DEFAULT 'low',
    last_alert_at TIMESTAMPTZ,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS journey_legs (
    id UUID PRIMARY KEY,
    journey_id UUID NOT NULL REFERENCES journeys(id) ON DELETE CASCADE,
    leg_order INT NOT NULL,
    train_number VARCHAR(32) NOT NULL,
    train_name TEXT NOT NULL,
    journey_date VARCHAR(16) NOT NULL DEFAULT '',
    source_code VARCHAR(16) NOT NULL,
    source_name TEXT NOT NULL,
    destination_code VARCHAR(16) NOT NULL,
    destination_name TEXT NOT NULL,
    scheduled_departure TIMESTAMPTZ NOT NULL,
    scheduled_arrival TIMESTAMPTZ NOT NULL,
    platform VARCHAR(16) NOT NULL DEFAULT ''
);

CREATE INDEX IF NOT EXISTS idx_journey_legs_journey_order ON journey_legs(journey_id, leg_order);

CREATE TABLE IF NOT EXISTS train_schedules (
    id UUID PRIMARY KEY,
    train_number VARCHAR(32) NOT NULL,
    train_name TEXT NOT NULL,
    origin_code VARCHAR(16) NOT NULL,
    destination_code VARCHAR(16) NOT NULL,
    departure_time TIMESTAMPTZ NOT NULL,
    arrival_time TIMESTAMPTZ NOT NULL,
    platform VARCHAR(16) NOT NULL DEFAULT '',
    runs_daily BOOLEAN NOT NULL DEFAULT TRUE
);

CREATE INDEX IF NOT EXISTS idx_train_schedules_corridor ON train_schedules(origin_code, destination_code, departure_time);

CREATE TABLE IF NOT EXISTS train_updates (
    id BIGSERIAL PRIMARY KEY,
    journey_id UUID NOT NULL REFERENCES journeys(id) ON DELETE CASCADE,
    train_number VARCHAR(32) NOT NULL,
    station_code VARCHAR(16) NOT NULL,
    current_location TEXT NOT NULL,
    delay_minutes INT NOT NULL,
    delay_trend_min_per_hr DOUBLE PRECISION NOT NULL DEFAULT 0,
    expected_arrival TIMESTAMPTZ NOT NULL,
    observed_platform VARCHAR(16) NOT NULL DEFAULT '',
    update_available BOOLEAN NOT NULL DEFAULT TRUE,
    updated_at TIMESTAMPTZ NOT NULL,
    source VARCHAR(64) NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_train_updates_journey_time ON train_updates(journey_id, updated_at DESC);

CREATE TABLE IF NOT EXISTS platform_transfers (
    id BIGSERIAL PRIMARY KEY,
    station_code VARCHAR(16) NOT NULL,
    from_platform VARCHAR(16) NOT NULL,
    to_platform VARCHAR(16) NOT NULL,
    estimated_minutes INT NOT NULL,
    distance_meters INT NOT NULL DEFAULT 150,
    path_type VARCHAR(32) NOT NULL DEFAULT 'footbridge',
    UNIQUE(station_code, from_platform, to_platform)
);

CREATE TABLE IF NOT EXISTS station_layouts (
    station_code VARCHAR(16) PRIMARY KEY,
    station_name TEXT NOT NULL DEFAULT '',
    canvas_width INT NOT NULL DEFAULT 720,
    canvas_height INT NOT NULL DEFAULT 400,
    notes TEXT NOT NULL DEFAULT '',
    blocks JSONB NOT NULL DEFAULT '[]'::jsonb,
    confirmed_count INT NOT NULL DEFAULT 0,
    incorrect_count INT NOT NULL DEFAULT 0,
    feedback_notes JSONB NOT NULL DEFAULT '[]'::jsonb,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS connection_risks (
    id BIGSERIAL PRIMARY KEY,
    journey_id UUID NOT NULL REFERENCES journeys(id) ON DELETE CASCADE,
    risk_level VARCHAR(32) NOT NULL,
    miss_probability DOUBLE PRECISION NOT NULL,
    connection_margin_minutes DOUBLE PRECISION NOT NULL,
    uncertainty_sigma_minutes DOUBLE PRECISION NOT NULL,
    staleness_minutes DOUBLE PRECISION NOT NULL,
    reliability VARCHAR(32) NOT NULL,
    hysteresis_decision TEXT NOT NULL,
    evaluated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_connection_risks_journey_time ON connection_risks(journey_id, evaluated_at DESC);

CREATE TABLE IF NOT EXISTS notifications (
    id UUID PRIMARY KEY,
    user_id UUID REFERENCES users(id) ON DELETE SET NULL,
    journey_id UUID NOT NULL REFERENCES journeys(id) ON DELETE CASCADE,
    risk_level VARCHAR(32) NOT NULL,
    title TEXT NOT NULL,
    message TEXT NOT NULL,
    miss_probability DOUBLE PRECISION NOT NULL,
    margin_minutes DOUBLE PRECISION NOT NULL,
    hysteresis_note TEXT NOT NULL,
    sent_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_notifications_journey_time ON notifications(journey_id, sent_at DESC);
