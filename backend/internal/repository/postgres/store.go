package postgres

import (
	"context"
	"encoding/json"
	"errors"
	"strings"
	"time"

	"fogmode/internal/domain"
	"github.com/google/uuid"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
)

// Store implements Fog Mode persistence backed by PostgreSQL using pgxpool.
type Store struct {
	pool *pgxpool.Pool
}

// NewStore wraps an initialized pgxpool.Pool.
func NewStore(pool *pgxpool.Pool) *Store {
	return &Store{pool: pool}
}

func (s *Store) Create(ctx context.Context, journey domain.Journey) (domain.Journey, error) {
	if journey.ID == "" {
		journey.ID = uuid.NewString()
	}
	now := time.Now().UTC()
	if journey.CreatedAt.IsZero() {
		journey.CreatedAt = now
	}
	journey.UpdatedAt = now

	tx, err := s.pool.Begin(ctx)
	if err != nil {
		return domain.Journey{}, err
	}
	defer func() { _ = tx.Rollback(ctx) }()

	_, err = tx.Exec(ctx, `
		INSERT INTO journeys (
			id, title, status, walking_speed, has_heavy_luggage,
			needs_accessibility, safety_buffer_minutes, active_alert_level,
			last_alert_at, created_at, updated_at
		) VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11)
	`,
		journey.ID, journey.Title, string(journey.Status),
		string(journey.Preferences.WalkingSpeed), journey.Preferences.HasHeavyLuggage,
		journey.Preferences.NeedsAccessibility, journey.Preferences.SafetyBufferMin,
		string(journey.ActiveAlert), journey.LastAlertAt,
		journey.CreatedAt, journey.UpdatedAt,
	)
	if err != nil {
		return domain.Journey{}, err
	}

	for i := range journey.Legs {
		if journey.Legs[i].ID == "" {
			journey.Legs[i].ID = uuid.NewString()
		}
		journey.Legs[i].JourneyID = journey.ID
		journey.Legs[i].LegOrder = i + 1
		leg := journey.Legs[i]
		_, err = tx.Exec(ctx, `
			INSERT INTO journey_legs (
				id, journey_id, leg_order, train_number, train_name, journey_date,
				source_code, source_name, destination_code, destination_name,
				scheduled_departure, scheduled_arrival, platform
			) VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13)
		`,
			leg.ID, leg.JourneyID, leg.LegOrder, leg.TrainNumber, leg.TrainName, leg.JourneyDate,
			leg.SourceCode, leg.SourceName, leg.DestinationCode, leg.DestinationName,
			leg.ScheduledDeparture, leg.ScheduledArrival, leg.Platform,
		)
		if err != nil {
			return domain.Journey{}, err
		}
	}

	if err := tx.Commit(ctx); err != nil {
		return domain.Journey{}, err
	}
	return journey, nil
}

func (s *Store) GetByID(ctx context.Context, id string) (domain.Journey, error) {
	var j domain.Journey
	var status, walkSpeed, activeAlert string
	err := s.pool.QueryRow(ctx, `
		SELECT id, title, status, walking_speed, has_heavy_luggage,
		       needs_accessibility, safety_buffer_minutes, active_alert_level,
		       last_alert_at, created_at, updated_at
		FROM journeys WHERE id = $1
	`, id).Scan(
		&j.ID, &j.Title, &status, &walkSpeed, &j.Preferences.HasHeavyLuggage,
		&j.Preferences.NeedsAccessibility, &j.Preferences.SafetyBufferMin,
		&activeAlert, &j.LastAlertAt, &j.CreatedAt, &j.UpdatedAt,
	)
	if err != nil {
		return domain.Journey{}, err
	}
	j.Status = domain.JourneyStatus(status)
	j.Preferences.WalkingSpeed = domain.WalkingSpeed(walkSpeed)
	j.ActiveAlert = domain.RiskLevel(activeAlert)

	legs, err := s.loadLegs(ctx, j.ID)
	if err != nil {
		return domain.Journey{}, err
	}
	j.Legs = legs
	return j, nil
}

func (s *Store) List(ctx context.Context) ([]domain.Journey, error) {
	rows, err := s.pool.Query(ctx, `
		SELECT id, title, status, walking_speed, has_heavy_luggage,
		       needs_accessibility, safety_buffer_minutes, active_alert_level,
		       last_alert_at, created_at, updated_at
		FROM journeys ORDER BY created_at ASC
	`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()

	var journeys []domain.Journey
	for rows.Next() {
		var j domain.Journey
		var status, walkSpeed, activeAlert string
		if err := rows.Scan(
			&j.ID, &j.Title, &status, &walkSpeed, &j.Preferences.HasHeavyLuggage,
			&j.Preferences.NeedsAccessibility, &j.Preferences.SafetyBufferMin,
			&activeAlert, &j.LastAlertAt, &j.CreatedAt, &j.UpdatedAt,
		); err != nil {
			return nil, err
		}
		j.Status = domain.JourneyStatus(status)
		j.Preferences.WalkingSpeed = domain.WalkingSpeed(walkSpeed)
		j.ActiveAlert = domain.RiskLevel(activeAlert)
		journeys = append(journeys, j)
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}

	for i := range journeys {
		legs, err := s.loadLegs(ctx, journeys[i].ID)
		if err != nil {
			return nil, err
		}
		journeys[i].Legs = legs
	}
	return journeys, nil
}

func (s *Store) Update(ctx context.Context, journey domain.Journey) (domain.Journey, error) {
	journey.UpdatedAt = time.Now().UTC()
	tx, err := s.pool.Begin(ctx)
	if err != nil {
		return domain.Journey{}, err
	}
	defer func() { _ = tx.Rollback(ctx) }()

	_, err = tx.Exec(ctx, `
		UPDATE journeys
		SET status = $2, walking_speed = $3, has_heavy_luggage = $4,
		    needs_accessibility = $5, safety_buffer_minutes = $6,
		    active_alert_level = $7, last_alert_at = $8, updated_at = $9
		WHERE id = $1
	`,
		journey.ID, string(journey.Status), string(journey.Preferences.WalkingSpeed),
		journey.Preferences.HasHeavyLuggage, journey.Preferences.NeedsAccessibility,
		journey.Preferences.SafetyBufferMin, string(journey.ActiveAlert),
		journey.LastAlertAt, journey.UpdatedAt,
	)
	if err != nil {
		return domain.Journey{}, err
	}

	for _, leg := range journey.Legs {
		_, err = tx.Exec(ctx, `UPDATE journey_legs SET platform = $2 WHERE id = $1`, leg.ID, leg.Platform)
		if err != nil {
			return domain.Journey{}, err
		}
	}

	if err := tx.Commit(ctx); err != nil {
		return domain.Journey{}, err
	}
	return journey, nil
}

func (s *Store) Delete(ctx context.Context, id string) error {
	_, err := s.pool.Exec(ctx, `DELETE FROM journeys WHERE id = $1`, id)
	return err
}

func (s *Store) loadLegs(ctx context.Context, journeyID string) ([]domain.JourneyLeg, error) {
	rows, err := s.pool.Query(ctx, `
		SELECT id, journey_id, leg_order, train_number, train_name, journey_date,
		       source_code, source_name, destination_code, destination_name,
		       scheduled_departure, scheduled_arrival, platform
		FROM journey_legs WHERE journey_id = $1 ORDER BY leg_order ASC
	`, journeyID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()

	var legs []domain.JourneyLeg
	for rows.Next() {
		var l domain.JourneyLeg
		if err := rows.Scan(
			&l.ID, &l.JourneyID, &l.LegOrder, &l.TrainNumber, &l.TrainName, &l.JourneyDate,
			&l.SourceCode, &l.SourceName, &l.DestinationCode, &l.DestinationName,
			&l.ScheduledDeparture, &l.ScheduledArrival, &l.Platform,
		); err != nil {
			return nil, err
		}
		legs = append(legs, l)
	}
	return legs, rows.Err()
}

func (s *Store) ListStations(ctx context.Context) ([]domain.Station, error) {
	rows, err := s.pool.Query(ctx, `
		SELECT id, code, name, latitude, longitude, platform_count, has_footbridge, has_underpass
		FROM stations ORDER BY code ASC
	`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()

	var out []domain.Station
	for rows.Next() {
		var st domain.Station
		if err := rows.Scan(&st.ID, &st.Code, &st.Name, &st.Latitude, &st.Longitude, &st.PlatformCount, &st.HasFootbridge, &st.HasUnderpass); err != nil {
			return nil, err
		}
		out = append(out, st)
	}
	return out, rows.Err()
}

func (s *Store) GetStationByCode(ctx context.Context, code string) (domain.Station, error) {
	var st domain.Station
	err := s.pool.QueryRow(ctx, `
		SELECT id, code, name, latitude, longitude, platform_count, has_footbridge, has_underpass
		FROM stations WHERE code = $1
	`, strings.ToUpper(code)).Scan(&st.ID, &st.Code, &st.Name, &st.Latitude, &st.Longitude, &st.PlatformCount, &st.HasFootbridge, &st.HasUnderpass)
	if errors.Is(err, pgx.ErrNoRows) {
		return domain.Station{Code: strings.ToUpper(code), Name: strings.ToUpper(code), PlatformCount: 6, HasFootbridge: true}, nil
	}
	return st, err
}

func (s *Store) GetPlatformTransfer(ctx context.Context, stationCode, fromPlatform, toPlatform string) (domain.PlatformTransfer, bool, error) {
	var tf domain.PlatformTransfer
	err := s.pool.QueryRow(ctx, `
		SELECT station_code, from_platform, to_platform, estimated_minutes, distance_meters, path_type
		FROM platform_transfers
		WHERE station_code = $1 AND from_platform = $2 AND to_platform = $3
	`, strings.ToUpper(stationCode), fromPlatform, toPlatform).Scan(
		&tf.StationCode, &tf.FromPlatform, &tf.ToPlatform, &tf.EstimatedMinutes, &tf.DistanceMeters, &tf.PathType,
	)
	if errors.Is(err, pgx.ErrNoRows) {
		return domain.PlatformTransfer{}, false, nil
	}
	if err != nil {
		return domain.PlatformTransfer{}, false, err
	}
	return tf, true, nil
}

func (s *Store) ListStationLayouts(ctx context.Context) ([]domain.StationLayout, error) {
	rows, err := s.pool.Query(ctx, `
		SELECT station_code, station_name, canvas_width, canvas_height, notes, blocks,
		       confirmed_count, incorrect_count, feedback_notes, updated_at
		FROM station_layouts ORDER BY station_code ASC
	`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()

	out := make([]domain.StationLayout, 0)
	for rows.Next() {
		var l domain.StationLayout
		var rawBlocks, rawNotes []byte
		if err := rows.Scan(&l.StationCode, &l.StationName, &l.CanvasWidth, &l.CanvasHeight, &l.Notes, &rawBlocks, &l.ConfirmedCount, &l.IncorrectCount, &rawNotes, &l.UpdatedAt); err != nil {
			return nil, err
		}
		_ = json.Unmarshal(rawBlocks, &l.Blocks)
		_ = json.Unmarshal(rawNotes, &l.FeedbackNotes)
		out = append(out, l)
	}
	return out, rows.Err()
}

func (s *Store) GetStationLayout(ctx context.Context, stationCode string) (domain.StationLayout, bool, error) {
	var l domain.StationLayout
	var rawBlocks, rawNotes []byte
	err := s.pool.QueryRow(ctx, `
		SELECT station_code, station_name, canvas_width, canvas_height, notes, blocks,
		       confirmed_count, incorrect_count, feedback_notes, updated_at
		FROM station_layouts WHERE station_code = $1
	`, strings.ToUpper(strings.TrimSpace(stationCode))).Scan(
		&l.StationCode, &l.StationName, &l.CanvasWidth, &l.CanvasHeight, &l.Notes, &rawBlocks,
		&l.ConfirmedCount, &l.IncorrectCount, &rawNotes, &l.UpdatedAt,
	)
	if errors.Is(err, pgx.ErrNoRows) {
		return domain.StationLayout{}, false, nil
	}
	if err != nil {
		return domain.StationLayout{}, false, err
	}
	_ = json.Unmarshal(rawBlocks, &l.Blocks)
	_ = json.Unmarshal(rawNotes, &l.FeedbackNotes)
	if l.Blocks == nil {
		l.Blocks = make([]domain.PlatformBlock, 0)
	}
	return l, true, nil
}

func (s *Store) SaveStationLayout(ctx context.Context, layout domain.StationLayout) (domain.StationLayout, error) {
	layout.StationCode = strings.ToUpper(strings.TrimSpace(layout.StationCode))
	if layout.CanvasWidth <= 0 {
		layout.CanvasWidth = 720
	}
	if layout.CanvasHeight <= 0 {
		layout.CanvasHeight = 380
	}
	layout.UpdatedAt = time.Now().UTC()
	rawBlocks, err := json.Marshal(layout.Blocks)
	if err != nil {
		return domain.StationLayout{}, err
	}
	rawNotes, err := json.Marshal(layout.FeedbackNotes)
	if err != nil {
		return domain.StationLayout{}, err
	}
	_, err = s.pool.Exec(ctx, `
		INSERT INTO station_layouts (
			station_code, station_name, canvas_width, canvas_height, notes, blocks,
			confirmed_count, incorrect_count, feedback_notes, updated_at
		)
		VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10)
		ON CONFLICT (station_code) DO UPDATE SET
			station_name = EXCLUDED.station_name,
			canvas_width = EXCLUDED.canvas_width,
			canvas_height = EXCLUDED.canvas_height,
			notes = EXCLUDED.notes,
			blocks = EXCLUDED.blocks,
			confirmed_count = EXCLUDED.confirmed_count,
			incorrect_count = EXCLUDED.incorrect_count,
			feedback_notes = EXCLUDED.feedback_notes,
			updated_at = EXCLUDED.updated_at
	`, layout.StationCode, layout.StationName, layout.CanvasWidth, layout.CanvasHeight, layout.Notes, rawBlocks,
		layout.ConfirmedCount, layout.IncorrectCount, rawNotes, layout.UpdatedAt)
	return layout, err
}

func (s *Store) SaveTrainUpdate(ctx context.Context, journeyID string, update domain.TrainStatusUpdate) error {
	_, err := s.pool.Exec(ctx, `
		INSERT INTO train_updates (
			journey_id, train_number, station_code, current_location,
			delay_minutes, delay_trend_min_per_hr, expected_arrival,
			observed_platform, update_available, updated_at, source
		) VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11)
	`,
		journeyID, update.TrainNumber, update.StationCode, update.CurrentLocation,
		update.DelayMinutes, update.DelayTrendMinPerHr, update.ExpectedArrival,
		update.ObservedPlatform, update.UpdateAvailable, update.UpdatedAt, update.Source,
	)
	return err
}

func (s *Store) GetLatestTrainUpdate(ctx context.Context, journeyID string) (*domain.TrainStatusUpdate, error) {
	var u domain.TrainStatusUpdate
	err := s.pool.QueryRow(ctx, `
		SELECT train_number, station_code, current_location, delay_minutes,
		       delay_trend_min_per_hr, expected_arrival, observed_platform,
		       update_available, updated_at, source
		FROM train_updates WHERE journey_id = $1 ORDER BY updated_at DESC LIMIT 1
	`, journeyID).Scan(
		&u.TrainNumber, &u.StationCode, &u.CurrentLocation, &u.DelayMinutes,
		&u.DelayTrendMinPerHr, &u.ExpectedArrival, &u.ObservedPlatform,
		&u.UpdateAvailable, &u.UpdatedAt, &u.Source,
	)
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	return &u, nil
}

func (s *Store) SaveRiskAssessment(ctx context.Context, a domain.RiskAssessment) error {
	_, err := s.pool.Exec(ctx, `
		INSERT INTO connection_risks (
			journey_id, risk_level, miss_probability, connection_margin_minutes,
			uncertainty_sigma_minutes, staleness_minutes, reliability, hysteresis_decision, evaluated_at
		) VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9)
	`,
		a.JourneyID, string(a.RiskLevel), a.MissProbability, a.ConnectionMarginMin,
		a.UncertaintySigmaMin, a.StalenessMinutes, string(a.Reliability), a.HysteresisDecision, a.EvaluatedAt,
	)
	return err
}

func (s *Store) GetLatestRiskAssessment(_ context.Context, _ string) (*domain.RiskAssessment, error) {
	return nil, nil
}

func (s *Store) SaveNotification(ctx context.Context, n domain.AlertNotification) error {
	_, err := s.pool.Exec(ctx, `
		INSERT INTO notifications (
			id, journey_id, risk_level, title, message,
			miss_probability, margin_minutes, hysteresis_note, sent_at
		) VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9)
	`, n.ID, n.JourneyID, string(n.RiskLevel), n.Title, n.Message, n.MissProbability, n.MarginMinutes, n.HysteresisNote, n.SentAt)
	return err
}

func (s *Store) ListNotifications(ctx context.Context, journeyID string) ([]domain.AlertNotification, error) {
	rows, err := s.pool.Query(ctx, `
		SELECT id, journey_id, risk_level, title, message,
		       miss_probability, margin_minutes, hysteresis_note, sent_at
		FROM notifications WHERE journey_id = $1 ORDER BY sent_at DESC LIMIT 30
	`, journeyID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()

	out := make([]domain.AlertNotification, 0)
	for rows.Next() {
		var n domain.AlertNotification
		var level string
		if err := rows.Scan(&n.ID, &n.JourneyID, &level, &n.Title, &n.Message, &n.MissProbability, &n.MarginMinutes, &n.HysteresisNote, &n.SentAt); err != nil {
			return nil, err
		}
		n.RiskLevel = domain.RiskLevel(level)
		out = append(out, n)
	}
	return out, rows.Err()
}
