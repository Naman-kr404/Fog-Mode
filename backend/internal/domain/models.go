package domain

import (
	"errors"
	"fmt"
	"strings"
	"time"

	"github.com/google/uuid"
)

// WalkingSpeed represents passenger mobility pacing at interchange stations.
type WalkingSpeed string

const (
	WalkingFast     WalkingSpeed = "fast"
	WalkingNormal   WalkingSpeed = "normal"
	WalkingLuggage  WalkingSpeed = "luggage"
	WalkingAssisted WalkingSpeed = "assisted"
)

// RiskLevel represents the calibrated connection-miss risk category.
type RiskLevel string

const (
	RiskLow      RiskLevel = "low"
	RiskMedium   RiskLevel = "medium"
	RiskHigh     RiskLevel = "high"
	RiskCritical RiskLevel = "critical"
)

// ReliabilityLevel communicates how trustworthy a prediction is given update freshness and platform knowledge.
type ReliabilityLevel string

const (
	ReliabilityHigh   ReliabilityLevel = "high"
	ReliabilityMedium ReliabilityLevel = "medium"
	ReliabilityLow    ReliabilityLevel = "low"
)

// JourneyStatus tracks the lifecycle state of a monitored journey.
type JourneyStatus string

const (
	JourneyMonitoring JourneyStatus = "monitoring"
	JourneyCompleted  JourneyStatus = "completed"
	JourneyMissed     JourneyStatus = "missed"
)

// Station represents a railway station with coordinates and interchange geometry.
type Station struct {
	ID            string  `json:"id"`
	Code          string  `json:"code"`
	Name          string  `json:"name"`
	Latitude      float64 `json:"latitude"`
	Longitude     float64 `json:"longitude"`
	PlatformCount int     `json:"platform_count"`
	HasFootbridge bool    `json:"has_footbridge"`
	HasUnderpass  bool    `json:"has_underpass"`
}

// PlatformTransfer describes the physical transfer estimate between two platforms at a station.
type PlatformTransfer struct {
	StationCode      string `json:"station_code"`
	FromPlatform     string `json:"from_platform"`
	ToPlatform       string `json:"to_platform"`
	EstimatedMinutes int    `json:"estimated_minutes"`
	DistanceMeters   int    `json:"distance_meters"`
	PathType         string `json:"path_type"` // "same_platform", "footbridge", "underpass", "island_platform"
}

// BridgeWaypoint links a footover bridge (or underpass) to a specific platform's GPS & canvas coordinates.
type BridgeWaypoint struct {
	PlatformNumber string  `json:"platform_number" dynamodbav:"platform_number"`
	Lat            float64 `json:"lat" dynamodbav:"lat"`
	Lon            float64 `json:"lon" dynamodbav:"lon"`
	X              int     `json:"x" dynamodbav:"x"`
	Y              int     `json:"y" dynamodbav:"y"`
}

// BlockPlacement describes suggested 2D canvas coordinates for an unverified block.
type BlockPlacement struct {
	X      int `json:"x"`
	Y      int `json:"y"`
	Width  int `json:"width"`
	Height int `json:"height"`
}

// PlatformBlock represents a draggable or crowdsourced rectangular element on a station layout map.
type PlatformBlock struct {
	ID                 string           `json:"id" dynamodbav:"id"`
	Kind               string           `json:"kind" dynamodbav:"kind"` // "platform", "footbridge", "underpass", "entrance"
	PlatformNumber     string           `json:"platform_number" dynamodbav:"platform_number"`
	Label              string           `json:"label,omitempty" dynamodbav:"label,omitempty"`
	X                  int              `json:"x" dynamodbav:"x"`
	Y                  int              `json:"y" dynamodbav:"y"`
	Width              int              `json:"width" dynamodbav:"width"`
	Height             int              `json:"height" dynamodbav:"height"`
	Lat                *float64         `json:"lat,omitempty" dynamodbav:"lat,omitempty"`
	Lon                *float64         `json:"lon,omitempty" dynamodbav:"lon,omitempty"`
	UserCount          int              `json:"user_count,omitempty" dynamodbav:"user_count,omitempty"`
	Confidence         float64          `json:"confidence,omitempty" dynamodbav:"confidence,omitempty"`
	Coordinates        []BridgeWaypoint `json:"coordinates,omitempty" dynamodbav:"coordinates,omitempty"`
	VerificationStatus string           `json:"verification_status,omitempty" dynamodbav:"-"`
	VerificationColor  string           `json:"verification_color,omitempty" dynamodbav:"-"`
	VerificationNote   string           `json:"verification_note,omitempty" dynamodbav:"-"`
	SuggestedPlacement *BlockPlacement  `json:"suggested_placement,omitempty" dynamodbav:"-"`
}

// StationLayout holds the 2D visual platform model for a railway station (manual, crowdsourced, or combined).
type StationLayout struct {
	StationCode     string          `json:"station_code" dynamodbav:"station_code"`
	StationName     string          `json:"station_name" dynamodbav:"station_name"`
	CanvasWidth     int             `json:"canvas_width" dynamodbav:"canvas_width"`
	CanvasHeight    int             `json:"canvas_height" dynamodbav:"canvas_height"`
	Notes           string          `json:"notes,omitempty" dynamodbav:"notes,omitempty"`
	Source          string          `json:"source,omitempty" dynamodbav:"source,omitempty"`
	SourceVersion   int             `json:"source_version,omitempty" dynamodbav:"source_version,omitempty"`
	UserCount       int             `json:"user_count,omitempty" dynamodbav:"user_count,omitempty"`
	VerifiedCount   int             `json:"verified_count,omitempty" dynamodbav:"-"`
	UnverifiedCount int             `json:"unverified_count,omitempty" dynamodbav:"-"`
	Blocks          []PlatformBlock `json:"blocks" dynamodbav:"blocks"`
	ConfirmedCount  int             `json:"confirmed_count" dynamodbav:"confirmed_count"`
	IncorrectCount  int             `json:"incorrect_count" dynamodbav:"incorrect_count"`
	FeedbackNotes   []string        `json:"feedback_notes,omitempty" dynamodbav:"feedback_notes,omitempty"`
	UpdatedAt       time.Time       `json:"updated_at" dynamodbav:"updated_at"`
}

// LayoutFeedbackInput captures traveller verification on whether a station map is accurate.
type LayoutFeedbackInput struct {
	Accurate bool   `json:"accurate"`
	Comment  string `json:"comment,omitempty"`
}

// JourneyLeg represents one train segment in a connecting journey.
type JourneyLeg struct {
	ID                 string    `json:"id"`
	JourneyID          string    `json:"journey_id"`
	LegOrder           int       `json:"leg_order"`
	TrainNumber        string    `json:"train_number"`
	TrainName          string    `json:"train_name"`
	JourneyDate        string    `json:"journey_date"` // YYYY-MM-DD train start date
	SourceCode         string    `json:"source_code"`
	SourceName         string    `json:"source_name"`
	DestinationCode    string    `json:"destination_code"`
	DestinationName    string    `json:"destination_name"`
	ScheduledDeparture time.Time `json:"scheduled_departure"`
	ScheduledArrival   time.Time `json:"scheduled_arrival"`
	Platform           string    `json:"platform"`
}

// PassengerPreferences customizes transfer time and safety buffer calculations.
type PassengerPreferences struct {
	WalkingSpeed       WalkingSpeed `json:"walking_speed"`
	HasHeavyLuggage    bool         `json:"has_heavy_luggage"`
	NeedsAccessibility bool         `json:"needs_accessibility"`
	SafetyBufferMin    int          `json:"safety_buffer_minutes"`
}

// Journey holds a passenger's connecting trip and current alert latch state.
type Journey struct {
	ID          string               `json:"id"`
	UserID      string               `json:"user_id"`
	Title       string               `json:"title"`
	Status      JourneyStatus        `json:"status"`
	Preferences PassengerPreferences `json:"preferences"`
	Legs        []JourneyLeg         `json:"legs"`
	ActiveAlert RiskLevel            `json:"active_alert_level"`
	LastAlertAt *time.Time           `json:"last_alert_at,omitempty"`
	CreatedAt   time.Time            `json:"created_at"`
	UpdatedAt   time.Time            `json:"updated_at"`
}

// TrainStatusUpdate captures a running-status observation for the arriving train.
type TrainStatusUpdate struct {
	TrainNumber        string    `json:"train_number"`
	StationCode        string    `json:"station_code"`
	CurrentLocation    string    `json:"current_location"`
	DelayMinutes       int       `json:"delay_minutes"`
	DelayTrendMinPerHr float64   `json:"delay_trend_min_per_hr"` // positive = delay worsening
	ExpectedArrival    time.Time `json:"expected_arrival"`
	ObservedPlatform   string    `json:"observed_platform,omitempty"`
	UpdateAvailable    bool      `json:"update_available"`
	UpdatedAt          time.Time `json:"updated_at"`
	Source             string    `json:"source"`
}

// StatusUpdateInput represents a user-reported or feed-ingested delay/platform update.
type StatusUpdateInput struct {
	DelayMinutes        int     `json:"delay_minutes"`
	DelayTrendMinPerHr  float64 `json:"delay_trend_min_per_hr"`
	ObservedPlatform    string  `json:"observed_platform"`
	SecondTrainPlatform string  `json:"second_train_platform"`
	UpdateAvailable     bool    `json:"update_available"`
	LastUpdatedMinAgo   int     `json:"last_updated_minutes_ago"`
	CurrentLocation     string  `json:"current_location"`
	Source              string  `json:"source,omitempty"`
}

// TransferBreakdown exposes the step-by-step platform transfer calculation.
type TransferBreakdown struct {
	StationCode          string  `json:"station_code"`
	FromPlatform         string  `json:"from_platform"`
	ToPlatform           string  `json:"to_platform"`
	PathType             string  `json:"path_type"`
	BaseTransferMinutes  float64 `json:"base_transfer_minutes"`
	AdjustedTransferMin  float64 `json:"adjusted_transfer_minutes"`
	SafetyBufferMinutes  float64 `json:"safety_buffer_minutes"`
	TotalRequiredMinutes float64 `json:"total_required_minutes"`
	PlatformKnown        bool    `json:"platform_known"`
	TransferExplanation  string  `json:"transfer_explanation"`
}

// RiskAssessment is the complete output of the Connection Risk Prediction Engine.
type RiskAssessment struct {
	JourneyID              string            `json:"journey_id"`
	ScheduledConnectionMin float64           `json:"scheduled_connection_minutes"`
	ActualAvailableMin     float64           `json:"actual_available_minutes"`
	ConnectionMarginMin    float64           `json:"connection_margin_minutes"` // M = D - A - T - B
	MissProbability        float64           `json:"miss_probability"`          // 0.0 .. 1.0
	UncertaintySigmaMin    float64           `json:"uncertainty_sigma_minutes"`
	StalenessMinutes       float64           `json:"staleness_minutes"`
	RiskLevel              RiskLevel         `json:"risk_level"`
	RiskLabel              string            `json:"risk_label"`
	Recommendation         string            `json:"recommendation"`
	Reliability            ReliabilityLevel  `json:"reliability"`
	ReliabilityNote        string            `json:"reliability_note"`
	Transfer               TransferBreakdown `json:"transfer"`
	FirstTrainDelayMin     int               `json:"first_train_delay_minutes"`
	FirstTrainExpectedArr  time.Time         `json:"first_train_expected_arrival"`
	SecondTrainDeparture   time.Time         `json:"second_train_departure"`
	TimeUntilDepartureMin  float64           `json:"time_until_departure_minutes"`
	HysteresisDecision     string            `json:"hysteresis_decision"`
	EvaluatedAt            time.Time         `json:"evaluated_at"`
}

// AlertNotification represents an alert recorded when risk crosses hysteresis thresholds.
type AlertNotification struct {
	ID              string    `json:"id"`
	JourneyID       string    `json:"journey_id"`
	RiskLevel       RiskLevel `json:"risk_level"`
	Title           string    `json:"title"`
	Message         string    `json:"message"`
	MissProbability float64   `json:"miss_probability"`
	MarginMinutes   float64   `json:"margin_minutes"`
	HysteresisNote  string    `json:"hysteresis_note"`
	SentAt          time.Time `json:"sent_at"`
}

// JourneySnapshot bundles a journey with its latest status, risk assessment, and alert log.
type JourneySnapshot struct {
	Journey       Journey             `json:"journey"`
	LatestUpdate  *TrainStatusUpdate  `json:"latest_update"`
	Risk          *RiskAssessment     `json:"risk"`
	Notifications []AlertNotification `json:"notifications"`
}

// TelemetrySample represents a 1-second GPS + optional barometer reading collected near a station.
type TelemetrySample struct {
	RecordedAt       time.Time `json:"recorded_at" dynamodbav:"recorded_at"`
	Latitude         float64   `json:"latitude" dynamodbav:"latitude"`
	Longitude        float64   `json:"longitude" dynamodbav:"longitude"`
	AccuracyMeters   *float64  `json:"accuracy_meters,omitempty" dynamodbav:"accuracy_meters,omitempty"`
	SpeedMps         *float64  `json:"speed_mps,omitempty" dynamodbav:"speed_mps,omitempty"`
	GpsAltitudeM     *float64  `json:"gps_altitude_m,omitempty" dynamodbav:"gps_altitude_m,omitempty"`
	BarometerPresent bool      `json:"barometer_present" dynamodbav:"barometer_present"`
	PressureHpa      *float64  `json:"pressure_hpa,omitempty" dynamodbav:"pressure_hpa,omitempty"`
	BaroAltitudeM    *float64  `json:"baro_altitude_m,omitempty" dynamodbav:"baro_altitude_m,omitempty"`
}

// TelemetryRetention defines how long crowdsourced station telemetry chunks are kept before TTL expiry.
const TelemetryRetention = 7 * 24 * time.Hour

// StationTelemetryChunk stores a 30-60 second batch of 1Hz crowdsourced sensor samples with 7-day TTL.
type StationTelemetryChunk struct {
	StationDateKey    string            `json:"station_date_key" dynamodbav:"station_date_key"`
	ChunkID           string            `json:"chunk_id" dynamodbav:"chunk_id"`
	StationCode       string            `json:"station_code" dynamodbav:"station_code"`
	SessionID         string            `json:"session_id" dynamodbav:"session_id"`
	AnonymousUserID   string            `json:"anonymous_user_id,omitempty" dynamodbav:"anonymous_user_id,omitempty"`
	TrainNumber       string            `json:"train_number,omitempty" dynamodbav:"train_number,omitempty"`
	PlatformScheduled string            `json:"platform_scheduled,omitempty" dynamodbav:"platform_scheduled,omitempty"`
	PlatformActual    *string           `json:"platform_actual,omitempty" dynamodbav:"platform_actual,omitempty"`
	Direction         string            `json:"direction,omitempty" dynamodbav:"direction,omitempty"`
	ChunkStart        time.Time         `json:"chunk_start" dynamodbav:"chunk_start"`
	ChunkEnd          time.Time         `json:"chunk_end" dynamodbav:"chunk_end"`
	SampleCount       int               `json:"sample_count" dynamodbav:"sample_count"`
	UploadedAt        time.Time         `json:"uploaded_at" dynamodbav:"uploaded_at"`
	ExpiresAt         int64             `json:"expires_at" dynamodbav:"expires_at"`
	Samples           []TelemetrySample `json:"samples" dynamodbav:"samples"`
}

// Normalize validates and stamps keys, timestamps, and 7-day TTL expiry on a telemetry chunk.
func (c StationTelemetryChunk) Normalize(now time.Time) (StationTelemetryChunk, error) {
	code := strings.ToUpper(strings.TrimSpace(c.StationCode))
	if code == "" {
		return StationTelemetryChunk{}, errors.New("station_code is required")
	}
	if len(c.Samples) == 0 {
		return StationTelemetryChunk{}, errors.New("samples cannot be empty")
	}
	if len(c.Samples) > 300 {
		return StationTelemetryChunk{}, errors.New("samples batch cannot exceed 300 points")
	}

	if strings.TrimSpace(c.SessionID) == "" {
		c.SessionID = uuid.NewString()
	}
	c.AnonymousUserID = strings.TrimSpace(c.AnonymousUserID)
	c.TrainNumber = strings.TrimSpace(c.TrainNumber)
	c.PlatformScheduled = strings.TrimSpace(c.PlatformScheduled)
	c.Direction = strings.ToLower(strings.TrimSpace(c.Direction))
	if c.ChunkStart.IsZero() {
		c.ChunkStart = c.Samples[0].RecordedAt
	}
	if c.ChunkStart.IsZero() {
		c.ChunkStart = now
	}
	c.ChunkStart = c.ChunkStart.UTC()

	if c.ChunkEnd.IsZero() {
		c.ChunkEnd = c.Samples[len(c.Samples)-1].RecordedAt
	}
	if c.ChunkEnd.IsZero() {
		c.ChunkEnd = now
	}
	c.ChunkEnd = c.ChunkEnd.UTC()

	c.StationCode = code
	c.SampleCount = len(c.Samples)
	c.UploadedAt = now.UTC()
	c.ExpiresAt = now.UTC().Add(TelemetryRetention).Unix()
	c.StationDateKey = fmt.Sprintf("%s#%s", code, c.ChunkStart.Format("2006-01-02"))
	if strings.TrimSpace(c.ChunkID) == "" {
		c.ChunkID = fmt.Sprintf("%013d#%s", c.ChunkStart.UnixMilli(), c.SessionID)
	}

	samples := make([]TelemetrySample, len(c.Samples))
	copy(samples, c.Samples)
	for i := range samples {
		if samples[i].RecordedAt.IsZero() {
			samples[i].RecordedAt = c.ChunkStart.Add(time.Duration(i) * time.Second)
		} else {
			samples[i].RecordedAt = samples[i].RecordedAt.UTC()
		}
	}
	c.Samples = samples
	return c, nil
}

// NavigationNode represents a clustered spatial landmark inside a railway station navigation graph.
type NavigationNode struct {
	NodeID        string  `json:"node_id" dynamodbav:"node_id"`
	Type          string  `json:"type" dynamodbav:"type"`
	Lat           float64 `json:"lat" dynamodbav:"lat"`
	Lon           float64 `json:"lon" dynamodbav:"lon"`
	PlatformLabel string  `json:"platform_label" dynamodbav:"platform_label"`
	UserCount     int     `json:"user_count" dynamodbav:"user_count"`
	Confidence    float64 `json:"confidence" dynamodbav:"confidence"`
}

// NavigationEdge represents a walkable or vertical transition connecting two navigation nodes.
type NavigationEdge struct {
	FromNode     string  `json:"from_node" dynamodbav:"from_node"`
	ToNode       string  `json:"to_node" dynamodbav:"to_node"`
	DistanceM    float64 `json:"distance_m" dynamodbav:"distance_m"`
	LevelChangeM float64 `json:"level_change_m" dynamodbav:"level_change_m"`
}

// PlatformAnchorIndex indexes node IDs belonging to a specific platform number.
type PlatformAnchorIndex struct {
	AccessNodeIDs       []string `json:"access_node_ids" dynamodbav:"access_node_ids"`
	BoardingZoneNodeIDs []string `json:"boarding_zone_node_ids" dynamodbav:"boarding_zone_node_ids"`
}

// NavigationRouteStep describes a human-readable navigation instruction along the graph.
type NavigationRouteStep struct {
	NodeID       string  `json:"node_id"`
	Type         string  `json:"type"`
	Instruction  string  `json:"instruction"`
	DistanceM    float64 `json:"distance_m"`
	LevelChangeM float64 `json:"level_change_m"`
	Confidence   float64 `json:"confidence,omitempty"`
	UserCount    int     `json:"user_count,omitempty"`
}

// StationNavigationLayout matches the Python pipeline's `station_layouts` DynamoDB output schema.
type StationNavigationLayout struct {
	StationID  string                         `json:"station_id" dynamodbav:"station_id"`
	Version    int                            `json:"version" dynamodbav:"version"`
	UpdatedAt  string                         `json:"updated_at" dynamodbav:"updated_at"`
	TraceCount int                            `json:"trace_count" dynamodbav:"trace_count"`
	UserCount  int                            `json:"user_count" dynamodbav:"user_count"`
	Nodes      []NavigationNode               `json:"nodes" dynamodbav:"nodes"`
	Edges      []NavigationEdge               `json:"edges" dynamodbav:"edges"`
	Platforms  map[string]PlatformAnchorIndex `json:"platforms" dynamodbav:"platforms"`
	RouteSteps []NavigationRouteStep          `json:"route_steps,omitempty" dynamodbav:"-"`
}

// ComputeNavigationRoute computes shortest-hop walking + bridge/subway steps to targetPlatform.
func ComputeNavigationRoute(layout StationNavigationLayout, targetPlatform, fromPlatform string) []NavigationRouteStep {
	targetPlatform = strings.TrimSpace(targetPlatform)
	fromPlatform = strings.TrimSpace(fromPlatform)
	if targetPlatform == "" {
		return nil
	}
	pfIdx, ok := layout.Platforms[targetPlatform]
	if !ok || len(pfIdx.AccessNodeIDs) == 0 {
		return nil
	}

	nodeByID := make(map[string]NavigationNode, len(layout.Nodes))
	for _, n := range layout.Nodes {
		nodeByID[n.NodeID] = n
	}

	targetSet := make(map[string]bool, len(pfIdx.AccessNodeIDs))
	for _, id := range pfIdx.AccessNodeIDs {
		targetSet[id] = true
	}

	adj := make(map[string][]NavigationEdge)
	for _, e := range layout.Edges {
		adj[e.FromNode] = append(adj[e.FromNode], e)
	}

	var startIDs []string
	if fromPlatform != "" {
		if fromIdx, exists := layout.Platforms[fromPlatform]; exists {
			startIDs = append(startIDs, fromIdx.AccessNodeIDs...)
		}
	}
	if len(startIDs) == 0 {
		for _, n := range layout.Nodes {
			if n.Type == "entrance" {
				startIDs = append(startIDs, n.NodeID)
			}
		}
	}
	if len(startIDs) == 0 {
		for _, n := range layout.Nodes {
			if n.Type == "platform_access" && !targetSet[n.NodeID] {
				startIDs = append(startIDs, n.NodeID)
			}
		}
	}

	if len(startIDs) == 0 {
		steps := make([]NavigationRouteStep, 0, len(pfIdx.AccessNodeIDs))
		for _, id := range pfIdx.AccessNodeIDs {
			if n, found := nodeByID[id]; found {
				steps = append(steps, NavigationRouteStep{
					NodeID:      n.NodeID,
					Type:        n.Type,
					Instruction: fmt.Sprintf("Proceed to Platform %s", targetPlatform),
					Confidence:  n.Confidence,
					UserCount:   n.UserCount,
				})
			}
		}
		return steps
	}

	type queueItem struct {
		path []NavigationEdge
	}
	visited := make(map[string]bool)
	var queue []queueItem
	for _, sid := range startIDs {
		if targetSet[sid] {
			continue
		}
		visited[sid] = true
		for _, edge := range adj[sid] {
			queue = append(queue, queueItem{path: []NavigationEdge{edge}})
		}
	}

	var bestPath []NavigationEdge
	for len(queue) > 0 {
		cur := queue[0]
		queue = queue[1:]
		lastEdge := cur.path[len(cur.path)-1]
		if targetSet[lastEdge.ToNode] {
			bestPath = cur.path
			break
		}
		if visited[lastEdge.ToNode] {
			continue
		}
		visited[lastEdge.ToNode] = true
		for _, nxt := range adj[lastEdge.ToNode] {
			if !visited[nxt.ToNode] {
				nextPath := make([]NavigationEdge, len(cur.path)+1)
				copy(nextPath, cur.path)
				nextPath[len(cur.path)] = nxt
				queue = append(queue, queueItem{path: nextPath})
			}
		}
	}

	steps := make([]NavigationRouteStep, 0, len(bestPath)+1)
	if len(startIDs) > 0 {
		if startNode, found := nodeByID[startIDs[0]]; found {
			startLabel := "Start at station entrance"
			if startNode.PlatformLabel != "" {
				startLabel = fmt.Sprintf("Start at Platform %s stairs", startNode.PlatformLabel)
			}
			steps = append(steps, NavigationRouteStep{
				NodeID:      startNode.NodeID,
				Type:        startNode.Type,
				Instruction: startLabel,
				Confidence:  startNode.Confidence,
				UserCount:   startNode.UserCount,
			})
		}
	}

	for _, edge := range bestPath {
		toNode, found := nodeByID[edge.ToNode]
		if !found {
			continue
		}
		var instr string
		switch toNode.Type {
		case "bridge":
			instr = fmt.Sprintf("Climb footover bridge (~+%.1f m)", absFloat(edge.LevelChangeM))
		case "subway":
			instr = fmt.Sprintf("Take subway / underpass (~-%.1f m)", absFloat(edge.LevelChangeM))
		case "platform_access":
			pf := toNode.PlatformLabel
			if pf == "" {
				pf = targetPlatform
			}
			if edge.LevelChangeM < -1.0 {
				instr = fmt.Sprintf("Descend stairs (~%.1f m) to Platform %s", edge.LevelChangeM, pf)
			} else {
				instr = fmt.Sprintf("Walk %.0f m to Platform %s", edge.DistanceM, pf)
			}
		default:
			instr = fmt.Sprintf("Walk %.0f m", edge.DistanceM)
		}
		steps = append(steps, NavigationRouteStep{
			NodeID:       toNode.NodeID,
			Type:         toNode.Type,
			Instruction:  instr,
			DistanceM:    edge.DistanceM,
			LevelChangeM: edge.LevelChangeM,
			Confidence:   toNode.Confidence,
			UserCount:    toNode.UserCount,
		})
	}

	// Append boarding zone hint if present for target platform.
	if len(pfIdx.BoardingZoneNodeIDs) > 0 && len(bestPath) > 0 {
		lastNodeID := bestPath[len(bestPath)-1].ToNode
		for _, edge := range adj[lastNodeID] {
			for _, bid := range pfIdx.BoardingZoneNodeIDs {
				if edge.ToNode == bid {
					bNode := nodeByID[bid]
					steps = append(steps, NavigationRouteStep{
						NodeID:      bNode.NodeID,
						Type:        bNode.Type,
						Instruction: fmt.Sprintf("Walk %.0f m along Platform %s to boarding zone", edge.DistanceM, targetPlatform),
						DistanceM:   edge.DistanceM,
						Confidence:  bNode.Confidence,
						UserCount:   bNode.UserCount,
					})
					return steps
				}
			}
		}
	}
	return steps
}

func absFloat(v float64) float64 {
	if v < 0 {
		return -v
	}
	return v
}
