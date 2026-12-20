export type WalkingSpeed = 'fast' | 'normal' | 'luggage' | 'assisted';
export type RiskLevel = 'low' | 'medium' | 'high' | 'critical';
export type ReliabilityLevel = 'high' | 'medium' | 'low';

export interface Station {
  id: string;
  code: string;
  name: string;
  latitude: number;
  longitude: number;
  platform_count: number;
  has_footbridge: boolean;
  has_underpass: boolean;
}

export interface JourneyLeg {
  id: string;
  journey_id: string;
  leg_order: number;
  train_number: string;
  train_name: string;
  journey_date: string;
  source_code: string;
  source_name: string;
  destination_code: string;
  destination_name: string;
  scheduled_departure: string;
  scheduled_arrival: string;
  platform: string;
}

export interface PassengerPreferences {
  walking_speed: WalkingSpeed;
  has_heavy_luggage: boolean;
  needs_accessibility: boolean;
  safety_buffer_minutes: number;
}

export interface Journey {
  id: string;
  user_id: string;
  title: string;
  status: string;
  preferences: PassengerPreferences;
  legs: JourneyLeg[];
  active_alert_level: RiskLevel;
  last_alert_at?: string;
  created_at: string;
  updated_at: string;
}

export interface TrainStatusUpdate {
  train_number: string;
  station_code: string;
  current_location: string;
  delay_minutes: number;
  delay_trend_min_per_hr: number;
  expected_arrival: string;
  observed_platform?: string;
  update_available: boolean;
  updated_at: string;
  source: string;
}

export interface StatusUpdateInput {
  delay_minutes: number;
  delay_trend_min_per_hr: number;
  observed_platform: string;
  second_train_platform: string;
  update_available: boolean;
  last_updated_minutes_ago: number;
  current_location?: string;
  source?: string;
}

export interface TransferBreakdown {
  station_code: string;
  from_platform: string;
  to_platform: string;
  path_type: string;
  base_transfer_minutes: number;
  adjusted_transfer_minutes: number;
  safety_buffer_minutes: number;
  total_required_minutes: number;
  platform_known: boolean;
  transfer_explanation: string;
}

export interface RiskAssessment {
  journey_id: string;
  scheduled_connection_minutes: number;
  actual_available_minutes: number;
  connection_margin_minutes: number;
  miss_probability: number;
  uncertainty_sigma_minutes: number;
  staleness_minutes: number;
  risk_level: RiskLevel;
  risk_label: string;
  recommendation: string;
  reliability: ReliabilityLevel;
  reliability_note: string;
  transfer: TransferBreakdown;
  first_train_delay_minutes: number;
  first_train_expected_arrival: string;
  second_train_departure: string;
  time_until_departure_minutes: number;
  hysteresis_decision: string;
  evaluated_at: string;
}

export interface AlertNotification {
  id: string;
  journey_id: string;
  risk_level: RiskLevel;
  title: string;
  message: string;
  miss_probability: number;
  margin_minutes: number;
  hysteresis_note: string;
  sent_at: string;
}

export interface JourneySnapshot {
  journey: Journey;
  latest_update: TrainStatusUpdate | null;
  risk: RiskAssessment | null;
  notifications: AlertNotification[];
}

export interface NTESStopInfo {
  station_name: string;
  station_code: string;
  platform: string;
  platform_tentative: boolean;
  distance_km: number;
  type: string;
  is_current_station: boolean;
  scheduled_arrival?: string;
  expected_arrival?: string;
  scheduled_arrival_text: string;
  expected_arrival_text: string;
  arrival_delay_minutes: number;
  arrival_status: string;
  scheduled_departure?: string;
  expected_departure?: string;
  scheduled_departure_text: string;
  expected_departure_text: string;
  departure_delay_minutes: number;
  departure_status: string;
  is_expected: boolean;
}

export interface NTESTrainDetails {
  train_number: string;
  train_name: string;
  start_date: string;
  ntes_date: string;
  live_status_banner: string;
  current_station: string;
  stops: NTESStopInfo[];
  fetched_at: string;
}

export interface CommonInterchange {
  station_code: string;
  station_name: string;
  train1_arrival?: string;
  train1_expected_arrival?: string;
  train1_delay_minutes: number;
  train1_platform: string;
  train2_departure?: string;
  train2_platform: string;
  connection_gap_minutes?: number;
}

export interface ConnectionLookupResult {
  train1: NTESTrainDetails;
  train2: NTESTrainDetails;
  common_stations: CommonInterchange[];
  suggested_interchange: string;
}

export interface PlatformTransfer {
  station_code: string;
  from_platform: string;
  to_platform: string;
  estimated_minutes: number;
  distance_meters: number;
  path_type: string;
}

export type BlockKind = 'platform' | 'footbridge' | 'underpass' | 'entrance';

export interface PlatformBlock {
  id: string;
  kind: BlockKind;
  platform_number: string;
  label?: string;
  x: number;
  y: number;
  width: number;
  height: number;
}

export interface StationLayout {
  station_code: string;
  station_name: string;
  canvas_width: number;
  canvas_height: number;
  notes?: string;
  blocks: PlatformBlock[];
  confirmed_count?: number;
  incorrect_count?: number;
  feedback_notes?: string[];
  updated_at?: string;
}

export interface LayoutFeedbackInput {
  accurate: boolean;
  comment?: string;
}

export interface AlternateTrainOption {
  train_number: string;
  train_name: string;
  schedule_info: string;
  days_of_run: string;
  origin_code: string;
  destination_code: string;
  departure_timestamp: string;
  departure_time_text: string;
  arrival_time_text: string;
  duration: string;
  classes: string;
  minutes_after_arrival: number;
  can_make_transfer: boolean;
  is_next_day: boolean;
}

export interface AlternateTrainsResponse {
  origin_code: string;
  destination_code: string;
  first_train_expected_arrival: string;
  required_transfer_minutes: number;
  trains: AlternateTrainOption[];
  fetched_at: string;
}

export interface CreateJourneyPayload {
  title?: string;
  initial_delay_minutes?: number;
  preferences: PassengerPreferences;
  legs: {
    train_number: string;
    train_name: string;
    journey_date?: string;
    source_code: string;
    source_name?: string;
    destination_code: string;
    destination_name?: string;
    scheduled_departure: string;
    scheduled_arrival: string;
    platform?: string;
  }[];
}
