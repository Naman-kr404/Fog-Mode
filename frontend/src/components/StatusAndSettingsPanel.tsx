import React, { useEffect, useState } from 'react';
import type {
  Journey,
  PassengerPreferences,
  StatusUpdateInput,
  TrainStatusUpdate,
  WalkingSpeed,
} from '../types/fogmode';

interface Props {
  journey: Journey;
  latestUpdate: TrainStatusUpdate | null;
  stalenessMin: number;
  onRefreshNTES: () => void;
  onSubmitStatus: (input: StatusUpdateInput) => void;
  onUpdatePreferences: (prefs: PassengerPreferences) => void;
  isRefreshingNTES: boolean;
  refreshError: string | null;
  isSavingStatus: boolean;
  isSavingPrefs: boolean;
}

function formatClock(iso?: string): string {
  if (!iso) return '—';
  return new Date(iso).toLocaleTimeString([], {
    hour: '2-digit',
    minute: '2-digit',
    second: '2-digit',
  });
}

export const StatusAndSettingsPanel: React.FC<Props> = ({
  journey,
  latestUpdate,
  stalenessMin,
  onRefreshNTES,
  onSubmitStatus,
  onUpdatePreferences,
  isRefreshingNTES,
  refreshError,
  isSavingStatus,
  isSavingPrefs,
}) => {
  const leg1 = journey.legs[0];
  const leg2 = journey.legs[1];

  const [delayMin, setDelayMin] = useState<number>(latestUpdate?.delay_minutes ?? 0);
  const [trend, setTrend] = useState<number>(latestUpdate?.delay_trend_min_per_hr ?? 0);
  const [plat1, setPlat1] = useState<string>(leg1?.platform ?? '');
  const [plat2, setPlat2] = useState<string>(leg2?.platform ?? '');
  const [staleMin, setStaleMin] = useState<number>(Math.round(stalenessMin));
  const [updateAvailable, setUpdateAvailable] = useState<boolean>(
    latestUpdate?.update_available ?? true
  );

  const [walkingSpeed, setWalkingSpeed] = useState<WalkingSpeed>(journey.preferences.walking_speed);
  const [heavyLuggage, setHeavyLuggage] = useState<boolean>(journey.preferences.has_heavy_luggage);
  const [accessibility, setAccessibility] = useState<boolean>(journey.preferences.needs_accessibility);
  const [safetyBuffer, setSafetyBuffer] = useState<number>(journey.preferences.safety_buffer_minutes);

  useEffect(() => {
    setDelayMin(latestUpdate?.delay_minutes ?? 0);
    setTrend(latestUpdate?.delay_trend_min_per_hr ?? 0);
    setPlat1(leg1?.platform ?? '');
    setPlat2(leg2?.platform ?? '');
    setStaleMin(Math.round(stalenessMin));
    setUpdateAvailable(latestUpdate?.update_available ?? true);
  }, [journey.id, latestUpdate, leg1?.platform, leg2?.platform, stalenessMin]);

  useEffect(() => {
    setWalkingSpeed(journey.preferences.walking_speed);
    setHeavyLuggage(journey.preferences.has_heavy_luggage);
    setAccessibility(journey.preferences.needs_accessibility);
    setSafetyBuffer(journey.preferences.safety_buffer_minutes);
  }, [journey.id, journey.preferences]);

  const handleStatusSubmit = (e: React.FormEvent) => {
    e.preventDefault();
    onSubmitStatus({
      delay_minutes: delayMin,
      delay_trend_min_per_hr: trend,
      observed_platform: plat1.trim(),
      second_train_platform: plat2.trim(),
      update_available: updateAvailable,
      last_updated_minutes_ago: staleMin,
      source: 'passenger_input',
    });
  };

  const handlePrefsSubmit = (e: React.FormEvent) => {
    e.preventDefault();
    onUpdatePreferences({
      walking_speed: walkingSpeed,
      has_heavy_luggage: heavyLuggage,
      needs_accessibility: accessibility,
      safety_buffer_minutes: safetyBuffer,
    });
  };

  const isLiveNTES = latestUpdate?.source === 'ntes_live';
  const currentDelay = latestUpdate?.delay_minutes ?? 0;

  return (
    <div className="space-y-5">
      {/* Card 1: Live NTES Feed Refresh */}
      <div className="rounded-lg border border-slate-200 bg-white p-5">
        <div className="flex items-center justify-between gap-2">
          <h3 className="text-sm font-semibold text-slate-900">
            Live NTES status · #{leg1?.train_number}
          </h3>
          <span className="rounded bg-slate-100 px-2 py-0.5 text-[11px] font-medium text-slate-600">
            {isLiveNTES ? 'NTES live' : 'Manual'}
          </span>
        </div>

        <p className="mt-1.5 text-xs text-slate-600">
          {latestUpdate?.current_location || 'No live status fetched yet.'}
        </p>

        <div className="mt-2 flex items-center justify-between text-xs text-slate-500 tabular-nums">
          <span>
            At {leg1?.destination_code}:{' '}
            <strong className="text-slate-900">
              {currentDelay > 0 ? `+${currentDelay}m late` : currentDelay < 0 ? `${currentDelay}m early` : 'On time'}
            </strong>
          </span>
          <span>Fetched {formatClock(latestUpdate?.updated_at)}</span>
        </div>

        <button
          type="button"
          onClick={onRefreshNTES}
          disabled={isRefreshingNTES}
          className="mt-3 w-full rounded-md bg-slate-900 px-3.5 py-2 text-xs font-semibold text-white hover:bg-slate-800 disabled:opacity-50"
        >
          {isRefreshingNTES ? 'Fetching NTES...' : 'Refresh live NTES status'}
        </button>

        {refreshError && <p className="mt-2 text-xs text-red-700">{refreshError}</p>}
      </div>

      {/* Card 2: Manual What-If / Delay Adjustment */}
      <form
        onSubmit={handleStatusSubmit}
        className="rounded-lg border border-slate-200 bg-white p-5"
      >
        <h3 className="text-sm font-semibold text-slate-900">Manual delay / what-if check</h3>
        <p className="mt-0.5 text-xs text-slate-500">
          Test how an additional delay or platform change affects your connection margin.
        </p>

        <div className="mt-3.5 space-y-3 text-xs">
          <div>
            <label className="block font-medium text-slate-700">
              Train 1 delay (minutes)
            </label>
            <div className="mt-1 flex items-center gap-2">
              <input
                type="number"
                min={-15}
                max={360}
                value={delayMin}
                onChange={(e) => setDelayMin(Number(e.target.value))}
                className="w-24 rounded-md border border-slate-300 px-2.5 py-1.5 text-sm tabular-nums text-slate-900 focus:border-blue-600 focus:outline-none"
              />
              <div className="flex flex-wrap gap-1">
                {[0, 10, 15, 20, 30].map((v) => (
                  <button
                    key={v}
                    type="button"
                    onClick={() => setDelayMin(v)}
                    className={`rounded border px-2 py-1 text-xs font-medium tabular-nums ${
                      delayMin === v
                        ? 'border-slate-900 bg-slate-900 text-white'
                        : 'border-slate-200 bg-slate-50 text-slate-700 hover:bg-slate-100'
                    }`}
                  >
                    {v === 0 ? '0m' : `+${v}m`}
                  </button>
                ))}
              </div>
            </div>
          </div>

          <div className="grid grid-cols-2 gap-3">
            <label className="block font-medium text-slate-700">
              Arrival platform
              <input
                type="text"
                value={plat1}
                onChange={(e) => setPlat1(e.target.value)}
                placeholder="e.g. 2 or blank"
                className="mt-1 w-full rounded-md border border-slate-300 px-2.5 py-1.5 text-sm text-slate-900 focus:border-blue-600 focus:outline-none"
              />
            </label>
            <label className="block font-medium text-slate-700">
              Departure platform
              <input
                type="text"
                value={plat2}
                onChange={(e) => setPlat2(e.target.value)}
                placeholder="e.g. 5 or blank"
                className="mt-1 w-full rounded-md border border-slate-300 px-2.5 py-1.5 text-sm text-slate-900 focus:border-blue-600 focus:outline-none"
              />
            </label>
          </div>

          <div className="grid grid-cols-2 gap-3">
            <label className="block font-medium text-slate-700">
              Last update (min ago)
              <input
                type="number"
                min={0}
                max={180}
                value={staleMin}
                onChange={(e) => setStaleMin(Number(e.target.value))}
                className="mt-1 w-full rounded-md border border-slate-300 px-2.5 py-1.5 text-sm tabular-nums text-slate-900 focus:border-blue-600 focus:outline-none"
              />
            </label>
            <label className="block font-medium text-slate-700">
              Delay trend
              <select
                value={trend}
                onChange={(e) => setTrend(Number(e.target.value))}
                className="mt-1 w-full rounded-md border border-slate-300 bg-white px-2.5 py-1.5 text-sm text-slate-900 focus:border-blue-600 focus:outline-none"
              >
                <option value={0}>Steady</option>
                <option value={15}>Increasing (+15m/hr)</option>
                <option value={-10}>Recovering (-10m/hr)</option>
              </select>
            </label>
          </div>

          <label className="flex items-center gap-2 text-slate-700">
            <input
              type="checkbox"
              checked={!updateAvailable}
              onChange={(e) => setUpdateAvailable(!e.target.checked)}
              className="rounded border-slate-300"
            />
            Live updates unavailable
          </label>

          <button
            type="submit"
            disabled={isSavingStatus}
            className="w-full rounded-md border border-slate-900 bg-white px-3.5 py-2 text-xs font-semibold text-slate-900 hover:bg-slate-50 disabled:opacity-50"
          >
            {isSavingStatus ? 'Recalculating...' : 'Apply manual delay'}
          </button>
        </div>
      </form>

      {/* Card 3: Transfer Preferences */}
      <form
        onSubmit={handlePrefsSubmit}
        className="rounded-lg border border-slate-200 bg-white p-5"
      >
        <h3 className="text-sm font-semibold text-slate-900">Transfer &amp; walking assumptions</h3>
        <div className="mt-3 space-y-3 text-xs">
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
                value={safetyBuffer}
                onChange={(e) => setSafetyBuffer(Number(e.target.value))}
                className="mt-1 w-full rounded-md border border-slate-300 px-2.5 py-1.5 text-sm tabular-nums text-slate-900"
              />
            </label>
          </div>

          <div className="flex flex-wrap gap-4 text-slate-700">
            <label className="flex items-center gap-2">
              <input
                type="checkbox"
                checked={heavyLuggage}
                onChange={(e) => setHeavyLuggage(e.target.checked)}
                className="rounded border-slate-300"
              />
              Heavy luggage (+2m)
            </label>
            <label className="flex items-center gap-2">
              <input
                type="checkbox"
                checked={accessibility}
                onChange={(e) => setAccessibility(e.target.checked)}
                className="rounded border-slate-300"
              />
              Step-free / lift (+3m)
            </label>
          </div>

          <button
            type="submit"
            disabled={isSavingPrefs}
            className="w-full rounded-md border border-slate-300 bg-white px-3.5 py-2 text-xs font-semibold text-slate-800 hover:bg-slate-50 disabled:opacity-50"
          >
            {isSavingPrefs ? 'Saving...' : 'Apply transfer settings'}
          </button>
        </div>
      </form>
    </div>
  );
};
