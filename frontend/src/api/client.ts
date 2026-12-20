import type {
  AlternateTrainsResponse,
  ConnectionLookupResult,
  CreateJourneyPayload,
  Journey,
  JourneySnapshot,
  LayoutFeedbackInput,
  PassengerPreferences,
  Station,
  StationLayout,
  StatusUpdateInput,
} from '../types/fogmode';

const API_BASE = import.meta.env.VITE_API_BASE ?? '';

async function request<T>(path: string, init?: RequestInit): Promise<T> {
  const res = await fetch(`${API_BASE}${path}`, {
    headers: {
      'Content-Type': 'application/json',
      ...(init?.headers ?? {}),
    },
    ...init,
  });

  if (!res.ok) {
    const text = await res.text();
    let msg = text || `Request failed with ${res.status}`;
    try {
      const parsed = JSON.parse(text) as { error?: string };
      if (parsed.error) msg = parsed.error;
    } catch {
      // keep raw text
    }
    throw new Error(msg);
  }

  if (res.status === 204) {
    return undefined as T;
  }

  return res.json() as Promise<T>;
}

export const api = {
  listStations: () => request<{ stations: Station[] }>('/api/v1/stations'),
  listStationLayouts: () => request<{ layouts: StationLayout[] }>('/api/v1/station-layouts'),
  getStationLayout: (code: string) =>
    request<StationLayout>(`/api/v1/stations/${encodeURIComponent(code)}/layout`),
  saveStationLayout: (code: string, layout: StationLayout) =>
    request<StationLayout>(`/api/v1/stations/${encodeURIComponent(code)}/layout`, {
      method: 'PUT',
      body: JSON.stringify(layout),
    }),
  submitLayoutFeedback: (code: string, input: LayoutFeedbackInput) =>
    request<StationLayout>(`/api/v1/stations/${encodeURIComponent(code)}/layout/feedback`, {
      method: 'POST',
      body: JSON.stringify(input),
    }),
  listJourneys: () => request<{ journeys: Journey[] }>('/api/v1/journeys'),
  getSnapshot: (id: string) => request<JourneySnapshot>(`/api/v1/journeys/${id}`),
  createJourney: (payload: CreateJourneyPayload) =>
    request<JourneySnapshot>('/api/v1/journeys', {
      method: 'POST',
      body: JSON.stringify(payload),
    }),
  deleteJourney: (id: string) =>
    request<void>(`/api/v1/journeys/${id}`, {
      method: 'DELETE',
    }),
  submitStatus: (id: string, input: StatusUpdateInput) =>
    request<JourneySnapshot>(`/api/v1/journeys/${id}/status`, {
      method: 'POST',
      body: JSON.stringify(input),
    }),
  refreshNTES: (id: string) =>
    request<JourneySnapshot>(`/api/v1/journeys/${id}/refresh`, {
      method: 'POST',
    }),
  findAlternateTrains: (id: string) =>
    request<AlternateTrainsResponse>(`/api/v1/journeys/${id}/alternatives`),
  updatePreferences: (id: string, prefs: PassengerPreferences) =>
    request<JourneySnapshot>(`/api/v1/journeys/${id}/preferences`, {
      method: 'PUT',
      body: JSON.stringify(prefs),
    }),
  lookupConnection: (payload: {
    train1_number: string;
    train1_date: string;
    train2_number: string;
    train2_date: string;
  }) =>
    request<ConnectionLookupResult>('/api/v1/ntes/connection-lookup', {
      method: 'POST',
      body: JSON.stringify(payload),
    }),
  streamURL: (id: string) => `${API_BASE}/api/v1/journeys/${id}/events`,
};
