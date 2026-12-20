import React, { useEffect, useState } from 'react';
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { api } from './api/client';
import { useJourneyStream } from './hooks/useJourneyStream';
import { ConnectionOverview } from './components/ConnectionOverview';
import { StatusAndSettingsPanel } from './components/StatusAndSettingsPanel';
import { AlertHistory } from './components/AlertHistory';
import { JourneyBuilderModal } from './components/JourneyBuilderModal';
import { StationPlatformMap } from './components/StationPlatformMap';
import { PlatformMapModal } from './components/PlatformMapModal';
import type {
  CreateJourneyPayload,
  PassengerPreferences,
  StatusUpdateInput,
} from './types/fogmode';

export const App: React.FC = () => {
  const queryClient = useQueryClient();
  const [selectedJourneyId, setSelectedJourneyId] = useState<string | null>(null);
  const [builderOpen, setBuilderOpen] = useState(false);
  const [mapModalState, setMapModalState] = useState<{
    open: boolean;
    stationCode?: string;
    stationName?: string;
  }>({ open: false });

  const journeysQuery = useQuery({
    queryKey: ['journeys'],
    queryFn: api.listJourneys,
  });

  const journeys = journeysQuery.data?.journeys ?? [];

  useEffect(() => {
    if (!selectedJourneyId && journeys.length > 0) {
      setSelectedJourneyId(journeys[0].id);
    } else if (
      selectedJourneyId &&
      journeys.length > 0 &&
      !journeys.some((j) => j.id === selectedJourneyId)
    ) {
      setSelectedJourneyId(journeys[0].id);
    }
  }, [journeys, selectedJourneyId]);

  const snapshotQuery = useQuery({
    queryKey: ['journey-snapshot', selectedJourneyId],
    queryFn: () => api.getSnapshot(selectedJourneyId!),
    enabled: Boolean(selectedJourneyId),
  });

  const { latestToast, dismissToast } = useJourneyStream(selectedJourneyId);

  const createMutation = useMutation({
    mutationFn: (payload: CreateJourneyPayload) => api.createJourney(payload),
    onSuccess: (snap) => {
      void queryClient.invalidateQueries({ queryKey: ['journeys'] });
      queryClient.setQueryData(['journey-snapshot', snap.journey.id], snap);
      setSelectedJourneyId(snap.journey.id);
      setBuilderOpen(false);
    },
  });

  const deleteMutation = useMutation({
    mutationFn: (id: string) => api.deleteJourney(id),
    onSuccess: () => {
      setSelectedJourneyId(null);
      void queryClient.invalidateQueries({ queryKey: ['journeys'] });
    },
  });

  const statusMutation = useMutation({
    mutationFn: ({ id, input }: { id: string; input: StatusUpdateInput }) =>
      api.submitStatus(id, input),
    onSuccess: (snap) => {
      queryClient.setQueryData(['journey-snapshot', snap.journey.id], snap);
    },
  });

  const refreshMutation = useMutation({
    mutationFn: (id: string) => api.refreshNTES(id),
    onSuccess: (snap) => {
      queryClient.setQueryData(['journey-snapshot', snap.journey.id], snap);
    },
  });

  const prefsMutation = useMutation({
    mutationFn: ({ id, prefs }: { id: string; prefs: PassengerPreferences }) =>
      api.updatePreferences(id, prefs),
    onSuccess: (snap) => {
      queryClient.setQueryData(['journey-snapshot', snap.journey.id], snap);
    },
  });

  const snapshot = snapshotQuery.data;

  const openCreateMapModal = (stationCode?: string, stationName?: string) => {
    setMapModalState({
      open: true,
      stationCode: stationCode || snapshot?.risk?.transfer.station_code || 'JTJ',
      stationName: stationName || snapshot?.journey.legs[0]?.destination_name,
    });
  };

  return (
    <div className="min-h-screen bg-[#f6f7f9] text-slate-900">
      <header className="border-b border-slate-200 bg-white">
        <div className="mx-auto flex max-w-5xl flex-wrap items-center justify-between gap-4 px-4 py-4 sm:px-6">
          <div>
            <h1 className="text-lg font-bold tracking-tight text-slate-900">Fog Mode</h1>
            <p className="text-xs text-slate-500">
              Train connection risk &amp; platform transfer checker
            </p>
          </div>
          <div className="flex items-center gap-2">
            <button
              type="button"
              onClick={() => openCreateMapModal()}
              className="rounded-md border border-slate-300 bg-white px-3.5 py-2 text-xs font-semibold text-slate-800 hover:bg-slate-50"
            >
              Create platform map
            </button>
            <button
              type="button"
              onClick={() => setBuilderOpen(true)}
              className="rounded-md bg-slate-900 px-3.5 py-2 text-xs font-semibold text-white hover:bg-slate-800"
            >
              + New trip
            </button>
          </div>
        </div>
      </header>

      <main className="mx-auto max-w-5xl space-y-5 px-4 py-6 sm:px-6">
        {latestToast && (
          <div className="flex items-start justify-between gap-4 rounded-lg border border-amber-300 bg-amber-50 p-3.5 text-xs text-amber-950">
            <div>
              <p className="font-semibold">{latestToast.title}</p>
              <p className="mt-0.5">{latestToast.message}</p>
            </div>
            <button
              type="button"
              onClick={dismissToast}
              className="font-medium text-amber-800 hover:underline"
            >
              Dismiss
            </button>
          </div>
        )}

        {/* Saved Trips Bar */}
        <div className="flex flex-wrap items-center gap-2">
          {journeys.map((j) => {
            const active = j.id === selectedJourneyId;
            return (
              <div
                key={j.id}
                className={`inline-flex items-center gap-2 rounded-md border px-3 py-1.5 text-xs ${
                  active
                    ? 'border-slate-900 bg-slate-900 text-white'
                    : 'border-slate-200 bg-white text-slate-700 hover:border-slate-300'
                }`}
              >
                <button
                  type="button"
                  onClick={() => setSelectedJourneyId(j.id)}
                  className="font-medium"
                >
                  {j.title}
                </button>
                {journeys.length > 1 && (
                  <button
                    type="button"
                    aria-label={`Remove ${j.title}`}
                    onClick={() => deleteMutation.mutate(j.id)}
                    className="opacity-60 hover:opacity-100"
                  >
                    ×
                  </button>
                )}
              </div>
            );
          })}
        </div>

        {snapshotQuery.isLoading && (
          <div className="rounded-lg border border-slate-200 bg-white p-8 text-center text-sm text-slate-500">
            Loading trip details...
          </div>
        )}

        {snapshotQuery.isError && (
          <div className="rounded-lg border border-red-200 bg-red-50 p-4 text-sm text-red-800">
            Could not reach the backend server on port 8080.
          </div>
        )}

        {snapshot && snapshot.risk && (
          <div className="grid gap-5 lg:grid-cols-3">
            <div className="space-y-5 lg:col-span-2">
              <ConnectionOverview snapshot={snapshot} />
              <StationPlatformMap
                defaultStationCode={snapshot.risk.transfer.station_code}
                defaultStationName={snapshot.journey.legs[0]?.destination_name}
                fromPlatform={snapshot.risk.transfer.from_platform}
                toPlatform={snapshot.risk.transfer.to_platform}
                onCreateMapClick={(code, name) => openCreateMapModal(code, name)}
              />
              <AlertHistory
                notifications={snapshot.notifications}
                hysteresisDecision={snapshot.risk.hysteresis_decision}
              />
            </div>
            <div>
              <StatusAndSettingsPanel
                journey={snapshot.journey}
                latestUpdate={snapshot.latest_update}
                stalenessMin={snapshot.risk.staleness_minutes}
                isRefreshingNTES={refreshMutation.isPending}
                refreshError={
                  refreshMutation.isError
                    ? refreshMutation.error instanceof Error
                      ? refreshMutation.error.message
                      : 'Failed to refresh from NTES'
                    : null
                }
                isSavingStatus={statusMutation.isPending}
                isSavingPrefs={prefsMutation.isPending}
                onRefreshNTES={() => refreshMutation.mutate(snapshot.journey.id)}
                onSubmitStatus={(input) =>
                  statusMutation.mutate({ id: snapshot.journey.id, input })
                }
                onUpdatePreferences={(prefs) =>
                  prefsMutation.mutate({ id: snapshot.journey.id, prefs })
                }
              />
            </div>
          </div>
        )}
      </main>

      <JourneyBuilderModal
        open={builderOpen}
        onClose={() => setBuilderOpen(false)}
        onCreate={(payload) => createMutation.mutate(payload)}
        isSubmitting={createMutation.isPending}
      />

      <PlatformMapModal
        open={mapModalState.open}
        initialStationCode={mapModalState.stationCode}
        initialStationName={mapModalState.stationName}
        onClose={() => setMapModalState({ open: false })}
        onSaved={() => {
          if (selectedJourneyId) {
            void queryClient.invalidateQueries({
              queryKey: ['journey-snapshot', selectedJourneyId],
            });
          }
        }}
      />
    </div>
  );
};

export default App;
