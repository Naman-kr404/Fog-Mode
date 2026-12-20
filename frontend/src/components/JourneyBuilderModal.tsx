import React, { useState } from 'react';
import { api } from '../api/client';
import type {
  ConnectionLookupResult,
  CreateJourneyPayload,
  NTESStopInfo,
  WalkingSpeed,
} from '../types/fogmode';

interface Props {
  open: boolean;
  onClose: () => void;
  onCreate: (payload: CreateJourneyPayload) => void;
  isSubmitting: boolean;
}

function todayISO(): string {
  const now = new Date();
  const y = now.getFullYear();
  const m = String(now.getMonth() + 1).padStart(2, '0');
  const d = String(now.getDate()).padStart(2, '0');
  return `${y}-${m}-${d}`;
}

function formatClock(iso?: string): string {
  if (!iso) return '—';
  return new Date(iso).toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' });
}

export const JourneyBuilderModal: React.FC<Props> = ({
  open,
  onClose,
  onCreate,
  isSubmitting,
}) => {
  const [train1No, setTrain1No] = useState('12608');
  const [train1Date, setTrain1Date] = useState(todayISO());
  const [train2No, setTrain2No] = useState('12640');
  const [train2Date, setTrain2Date] = useState(todayISO());

  const [lookupLoading, setLookupLoading] = useState(false);
  const [lookupError, setLookupError] = useState<string | null>(null);
  const [lookup, setLookup] = useState<ConnectionLookupResult | null>(null);

  const [boardingCode, setBoardingCode] = useState('');
  const [interchange1Code, setInterchange1Code] = useState('');
  const [interchange2Code, setInterchange2Code] = useState('');
  const [destCode, setDestCode] = useState('');

  const [walkingSpeed, setWalkingSpeed] = useState<WalkingSpeed>('normal');
  const [safetyBufferMin, setSafetyBufferMin] = useState(5);

  if (!open) return null;

  const handleFetchDetails = async (e: React.FormEvent) => {
    e.preventDefault();
    setLookupError(null);
    setLookupLoading(true);
    try {
      const res = await api.lookupConnection({
        train1_number: train1No.trim(),
        train1_date: train1Date,
        train2_number: train2No.trim(),
        train2_date: train2Date,
      });
      setLookup(res);

      const t1Stops = res.train1.stops;
      const t2Stops = res.train2.stops;
      setBoardingCode(t1Stops[0]?.station_code ?? '');
      setDestCode(t2Stops[t2Stops.length - 1]?.station_code ?? '');

      if (res.suggested_interchange) {
        setInterchange1Code(res.suggested_interchange);
        setInterchange2Code(res.suggested_interchange);
      } else {
        setInterchange1Code(t1Stops[t1Stops.length - 1]?.station_code ?? '');
        setInterchange2Code(t2Stops[0]?.station_code ?? '');
      }
    } catch (err) {
      setLookup(null);
      setLookupError(err instanceof Error ? err.message : 'Failed to fetch train details');
    } finally {
      setLookupLoading(false);
    }
  };

  const findStop = (stops: NTESStopInfo[], code: string): NTESStopInfo | undefined =>
    stops.find((s) => s.station_code === code);

  const handleInterchangeSelect = (code: string) => {
    setInterchange1Code(code);
    setInterchange2Code(code);
  };

  const handleCreate = (e: React.FormEvent) => {
    e.preventDefault();
    if (!lookup) return;

    const boardStop = findStop(lookup.train1.stops, boardingCode) ?? lookup.train1.stops[0];
    const arrStop =
      findStop(lookup.train1.stops, interchange1Code) ??
      lookup.train1.stops[lookup.train1.stops.length - 1];
    const depStop = findStop(lookup.train2.stops, interchange2Code) ?? lookup.train2.stops[0];
    const endStop =
      findStop(lookup.train2.stops, destCode) ??
      lookup.train2.stops[lookup.train2.stops.length - 1];

    const leg1Dep = boardStop.scheduled_departure ?? boardStop.scheduled_arrival ?? new Date().toISOString();
    const leg1Arr = arrStop.scheduled_arrival ?? arrStop.scheduled_departure ?? leg1Dep;
    const leg2Dep = depStop.scheduled_departure ?? depStop.scheduled_arrival ?? leg1Arr;
    const leg2Arr = endStop.scheduled_arrival ?? endStop.scheduled_departure ?? leg2Dep;

    onCreate({
      title: `${boardStop.station_code} → ${arrStop.station_code} → ${endStop.station_code}`,
      initial_delay_minutes: arrStop.arrival_delay_minutes ?? 0,
      preferences: {
        walking_speed: walkingSpeed,
        has_heavy_luggage: walkingSpeed === 'luggage',
        needs_accessibility: walkingSpeed === 'assisted',
        safety_buffer_minutes: safetyBufferMin,
      },
      legs: [
        {
          train_number: lookup.train1.train_number,
          train_name: lookup.train1.train_name || lookup.train1.train_number,
          journey_date: lookup.train1.start_date,
          source_code: boardStop.station_code,
          source_name: boardStop.station_name,
          destination_code: arrStop.station_code,
          destination_name: arrStop.station_name,
          scheduled_departure: leg1Dep,
          scheduled_arrival: leg1Arr,
          platform: arrStop.platform,
        },
        {
          train_number: lookup.train2.train_number,
          train_name: lookup.train2.train_name || lookup.train2.train_number,
          journey_date: lookup.train2.start_date,
          source_code: depStop.station_code,
          source_name: depStop.station_name,
          destination_code: endStop.station_code,
          destination_name: endStop.station_name,
          scheduled_departure: leg2Dep,
          scheduled_arrival: leg2Arr,
          platform: depStop.platform,
        },
      ],
    });
  };

  const selectedArr = lookup ? findStop(lookup.train1.stops, interchange1Code) : undefined;
  const selectedDep = lookup ? findStop(lookup.train2.stops, interchange2Code) : undefined;

  return (
    <div className="fixed inset-0 z-50 flex items-center justify-center bg-slate-900/40 p-4">
      <div className="max-h-[90vh] w-full max-w-xl overflow-y-auto rounded-lg border border-slate-200 bg-white p-6 shadow-lg">
        <div className="mb-4 flex items-center justify-between">
          <div>
            <h2 className="text-base font-semibold text-slate-900">Add connecting trip</h2>
            <p className="text-xs text-slate-500">
              Enter train numbers and start dates to fetch schedules, platforms, and live delays from NTES.
            </p>
          </div>
          <button
            type="button"
            onClick={onClose}
            className="text-sm text-slate-500 hover:text-slate-900"
          >
            Close
          </button>
        </div>

        {/* Step 1: Train Number + Date Input */}
        <form onSubmit={handleFetchDetails} className="space-y-3 text-xs">
          <div className="grid gap-3 sm:grid-cols-2">
            <div className="rounded-md border border-slate-200 p-3">
              <p className="mb-2 font-semibold text-slate-800">First train</p>
              <div className="space-y-2">
                <label className="block font-medium text-slate-700">
                  Train number
                  <input
                    required
                    value={train1No}
                    onChange={(e) => setTrain1No(e.target.value)}
                    placeholder="e.g. 12608"
                    className="mt-1 w-full rounded-md border border-slate-300 px-2.5 py-1.5 text-sm text-slate-900"
                  />
                </label>
                <label className="block font-medium text-slate-700">
                  Date of journey
                  <input
                    required
                    type="date"
                    value={train1Date}
                    onChange={(e) => setTrain1Date(e.target.value)}
                    className="mt-1 w-full rounded-md border border-slate-300 px-2.5 py-1.5 text-sm text-slate-900"
                  />
                </label>
              </div>
            </div>

            <div className="rounded-md border border-slate-200 p-3">
              <p className="mb-2 font-semibold text-slate-800">Connecting train</p>
              <div className="space-y-2">
                <label className="block font-medium text-slate-700">
                  Train number
                  <input
                    required
                    value={train2No}
                    onChange={(e) => setTrain2No(e.target.value)}
                    placeholder="e.g. 12640"
                    className="mt-1 w-full rounded-md border border-slate-300 px-2.5 py-1.5 text-sm text-slate-900"
                  />
                </label>
                <label className="block font-medium text-slate-700">
                  Date of journey
                  <input
                    required
                    type="date"
                    value={train2Date}
                    onChange={(e) => setTrain2Date(e.target.value)}
                    className="mt-1 w-full rounded-md border border-slate-300 px-2.5 py-1.5 text-sm text-slate-900"
                  />
                </label>
              </div>
            </div>
          </div>

          <button
            type="submit"
            disabled={lookupLoading}
            className="w-full rounded-md bg-slate-900 px-4 py-2 font-semibold text-white hover:bg-slate-800 disabled:opacity-50"
          >
            {lookupLoading ? 'Fetching train details from NTES...' : 'Fetch train details'}
          </button>

          {lookupError && (
            <div className="rounded-md border border-red-200 bg-red-50 p-3 text-red-800">
              {lookupError}
            </div>
          )}
        </form>

        {/* Step 2: Confirm Stations & Transfer Settings */}
        {lookup && (
          <form onSubmit={handleCreate} className="mt-5 space-y-4 border-t border-slate-200 pt-4 text-xs">
            <div className="grid gap-3 rounded-md bg-slate-50 p-3 sm:grid-cols-2">
              <div>
                <p className="font-semibold text-slate-900">
                  {lookup.train1.train_number} · {lookup.train1.train_name}
                </p>
                <p className="mt-0.5 text-slate-600">
                  {lookup.train1.live_status_banner || `${lookup.train1.stops.length} stops loaded`}
                </p>
              </div>
              <div>
                <p className="font-semibold text-slate-900">
                  {lookup.train2.train_number} · {lookup.train2.train_name}
                </p>
                <p className="mt-0.5 text-slate-600">
                  {lookup.train2.live_status_banner || `${lookup.train2.stops.length} stops loaded`}
                </p>
              </div>
            </div>

            {(lookup.common_stations ?? []).length > 0 && (
              <label className="block font-medium text-slate-700">
                Common interchange station
                <select
                  value={interchange1Code}
                  onChange={(e) => handleInterchangeSelect(e.target.value)}
                  className="mt-1 w-full rounded-md border border-slate-300 bg-white px-2.5 py-1.5 text-sm text-slate-900"
                >
                  {(lookup.common_stations ?? []).map((cs) => (
                    <option key={cs.station_code} value={cs.station_code}>
                      {cs.station_name} ({cs.station_code}) · T1 arr {formatClock(cs.train1_arrival)} → T2 dep{' '}
                      {formatClock(cs.train2_departure)}
                      {cs.connection_gap_minutes !== undefined ? ` (${cs.connection_gap_minutes}m gap)` : ''}
                    </option>
                  ))}
                </select>
              </label>
            )}

            <div className="grid gap-3 sm:grid-cols-2">
              <label className="block font-medium text-slate-700">
                Boarding station (Train 1)
                <select
                  value={boardingCode}
                  onChange={(e) => setBoardingCode(e.target.value)}
                  className="mt-1 w-full rounded-md border border-slate-300 bg-white px-2.5 py-1.5 text-sm text-slate-900"
                >
                  {lookup.train1.stops.map((s) => (
                    <option key={s.station_code} value={s.station_code}>
                      {s.station_name} ({s.station_code})
                    </option>
                  ))}
                </select>
              </label>

              <label className="block font-medium text-slate-700">
                Final destination (Train 2)
                <select
                  value={destCode}
                  onChange={(e) => setDestCode(e.target.value)}
                  className="mt-1 w-full rounded-md border border-slate-300 bg-white px-2.5 py-1.5 text-sm text-slate-900"
                >
                  {lookup.train2.stops.map((s) => (
                    <option key={s.station_code} value={s.station_code}>
                      {s.station_name} ({s.station_code})
                    </option>
                  ))}
                </select>
              </label>

              {(lookup.common_stations ?? []).length === 0 && (
                <>
                  <label className="block font-medium text-slate-700">
                    De-board Train 1 at
                    <select
                      value={interchange1Code}
                      onChange={(e) => setInterchange1Code(e.target.value)}
                      className="mt-1 w-full rounded-md border border-slate-300 bg-white px-2.5 py-1.5 text-sm text-slate-900"
                    >
                      {lookup.train1.stops.map((s) => (
                        <option key={s.station_code} value={s.station_code}>
                          {s.station_name} ({s.station_code})
                        </option>
                      ))}
                    </select>
                  </label>
                  <label className="block font-medium text-slate-700">
                    Board Train 2 at
                    <select
                      value={interchange2Code}
                      onChange={(e) => setInterchange2Code(e.target.value)}
                      className="mt-1 w-full rounded-md border border-slate-300 bg-white px-2.5 py-1.5 text-sm text-slate-900"
                    >
                      {lookup.train2.stops.map((s) => (
                        <option key={s.station_code} value={s.station_code}>
                          {s.station_name} ({s.station_code})
                        </option>
                      ))}
                    </select>
                  </label>
                </>
              )}
            </div>

            {selectedArr && selectedDep && (
              <div className="rounded-md border border-slate-200 px-3 py-2.5 text-slate-700">
                <p>
                  <strong>{selectedArr.station_code}</strong>: Train 1 arrives{' '}
                  <strong>{formatClock(selectedArr.scheduled_arrival)}</strong> (Plat{' '}
                  {selectedArr.platform || 'TBD'}, delay {selectedArr.arrival_delay_minutes}m) · Train 2
                  departs <strong>{formatClock(selectedDep.scheduled_departure)}</strong> (Plat{' '}
                  {selectedDep.platform || 'TBD'})
                </p>
              </div>
            )}

            <div className="grid grid-cols-2 gap-3">
              <label className="block font-medium text-slate-700">
                Walking speed
                <select
                  value={walkingSpeed}
                  onChange={(e) => setWalkingSpeed(e.target.value as WalkingSpeed)}
                  className="mt-1 w-full rounded-md border border-slate-300 bg-white px-2.5 py-1.5 text-sm text-slate-900"
                >
                  <option value="fast">Fast (0.8×)</option>
                  <option value="normal">Normal (1.0×)</option>
                  <option value="luggage">With luggage (1.3×)</option>
                  <option value="assisted">Assisted (1.6×)</option>
                </select>
              </label>
              <label className="block font-medium text-slate-700">
                Safety buffer (min)
                <input
                  type="number"
                  min={0}
                  max={30}
                  value={safetyBufferMin}
                  onChange={(e) => setSafetyBufferMin(Number(e.target.value))}
                  className="mt-1 w-full rounded-md border border-slate-300 px-2.5 py-1.5 text-sm text-slate-900"
                />
              </label>
            </div>

            <div className="flex justify-end gap-2 pt-2">
              <button
                type="button"
                onClick={onClose}
                className="rounded-md border border-slate-300 px-3.5 py-2 font-medium text-slate-700 hover:bg-slate-50"
              >
                Cancel
              </button>
              <button
                type="submit"
                disabled={isSubmitting}
                className="rounded-md bg-slate-900 px-4 py-2 font-semibold text-white hover:bg-slate-800 disabled:opacity-50"
              >
                {isSubmitting ? 'Saving...' : 'Start monitoring'}
              </button>
            </div>
          </form>
        )}
      </div>
    </div>
  );
};
