import { useEffect, useState } from 'react';
import { useQueryClient } from '@tanstack/react-query';
import { api } from '../api/client';
import type { AlertNotification, JourneySnapshot } from '../types/fogmode';

interface StreamEventPayload {
  type: 'snapshot' | 'alert' | 'heartbeat';
  journey_id?: string;
  payload: unknown;
  timestamp: string;
}

export function useJourneyStream(journeyId: string | null) {
  const queryClient = useQueryClient();
  const [connected, setConnected] = useState(false);
  const [latestToast, setLatestToast] = useState<AlertNotification | null>(null);

  useEffect(() => {
    if (!journeyId) {
      setConnected(false);
      return;
    }

    const source = new EventSource(api.streamURL(journeyId));

    source.onopen = () => {
      setConnected(true);
    };

    source.onerror = () => {
      setConnected(false);
    };

    source.addEventListener('snapshot', (event: MessageEvent) => {
      try {
        const parsed = JSON.parse(event.data) as StreamEventPayload;
        const snap = parsed.payload as JourneySnapshot;
        queryClient.setQueryData(['journey-snapshot', journeyId], snap);
      } catch {
        // Ignore malformed SSE payload
      }
    });

    source.addEventListener('alert', (event: MessageEvent) => {
      try {
        const parsed = JSON.parse(event.data) as StreamEventPayload;
        const notif = parsed.payload as AlertNotification;
        setLatestToast(notif);
        void queryClient.invalidateQueries({ queryKey: ['journey-snapshot', journeyId] });
      } catch {
        // Ignore malformed SSE payload
      }
    });

    return () => {
      source.close();
      setConnected(false);
    };
  }, [journeyId, queryClient]);

  return {
    connected,
    latestToast,
    dismissToast: () => setLatestToast(null),
  };
}
