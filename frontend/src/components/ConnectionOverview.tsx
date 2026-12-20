import React, { useEffect, useState } from 'react';
import { useMutation } from '@tanstack/react-query';
import { api } from '../api/client';
import type { AlternateTrainsResponse, JourneySnapshot, RiskLevel } from '../types/fogmode';

interface Props {
  snapshot: JourneySnapshot;
}

function formatTime(iso: string): string {
  return new Date(iso).toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' });
}

function verdictBannerClass(level: RiskLevel): string {
  switch (level) {
    case 'critical':
      return 'border-red-200 bg-red-50 text-red-950';
    case 'high':
      return 'border-orange-200 bg-orange-50 text-orange-950';
    case 'medium':
      return 'border-amber-200 bg-amber-50 text-amber-950';
    default:
      return 'border-emerald-200 bg-emerald-50 text-emerald-950';
  }
}

function badgeClass(level: RiskLevel): string {
  switch (level) {
    case 'critical':
      return 'bg-red-100 text-red-800';
    case 'high':
      return 'bg-orange-100 text-orange-800';
    case 'medium':
      return 'bg-amber-100 text-amber-800';
    default:
      return 'bg-emerald-100 text-emerald-800';
  }
}

export const ConnectionOverview: React.FC<Props> = ({ snapshot }) => {
  const { journey, latest_update, risk } = snapshot;
  const leg1 = journey.legs[0];
  const leg2 = journey.legs[1];

  const [alternates, setAlternates] = useState<AlternateTrainsResponse | null>(null);

  const altMutation = useMutation({
    mutationFn: (id: string) => api.findAlternateTrains(id),
    onSuccess: (data) => {
      setAlternates(data);
    },
  });

  // Clear stale alternate results if the user switches journeys or Train 1's expected arrival changes.
  useEffect(() => {
    setAlternates(null);
    altMutation.reset();
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [journey.id, risk?.first_train_expected_arrival]);

  if (!leg1 || !leg2 || !risk) return null;

  const missPct = Math.round(risk.miss_probability * 100);
  const delayMin = latest_update?.delay_minutes ?? 0;
  const marginPositive = risk.connection_margin_minutes >= 0;

  return (
    <div className="space-y-5">
      {/* Main Answer Banner */}
      <div className={`rounded-lg border p-5 ${verdictBannerClass(risk.risk_level)}`}>
        <div className="flex flex-wrap items-baseline justify-between gap-2">
          <div className="flex items-center gap-2.5">
            <span className={`rounded px-2 py-0.5 text-xs font-semibold ${badgeClass(risk.risk_level)}`}>
              {risk.risk_label}
            </span>
            <span className="text-sm font-medium tabular-nums">
              {missPct}% miss probability
            </span>
          </div>
          <div className="text-right">
            <span className="text-sm font-semibold tabular-nums">
              Margin: {marginPositive ? '+' : ''}
              {risk.connection_margin_minutes.toFixed(1)} min
            </span>
            <p className="text-[11px] opacity-75 tabular-nums">
              {risk.actual_available_minutes.toFixed(1)}m available −{' '}
              {risk.transfer.total_required_minutes.toFixed(1)}m transfer
            </p>
          </div>
        </div>

        <p className="mt-2.5 text-base font-medium leading-snug">{risk.recommendation}</p>
        <p className="mt-1.5 text-xs opacity-80">{risk.reliability_note}</p>

        <div className="mt-3 border-t border-current/15 pt-3 text-xs">
          <button
            type="button"
            disabled={altMutation.isPending}
            onClick={() => altMutation.mutate(journey.id)}
            className="font-semibold underline underline-offset-2 hover:opacity-80 disabled:opacity-50"
          >
            {altMutation.isPending
              ? `Finding later trains from ${leg2.source_code} to ${leg2.destination_code} on NTES...`
              : `Look up later trains from ${leg2.source_code} to ${leg2.destination_code} →`}
          </button>
        </div>
      </div>

      {/* Inline NTES Alternate Trains Results */}
      {altMutation.isError && (
        <div className="rounded-lg border border-red-200 bg-red-50 p-4 text-xs text-red-800">
          {altMutation.error instanceof Error
            ? altMutation.error.message
            : 'Could not fetch alternate trains from NTES.'}
        </div>
      )}

      {alternates && (
        <div className="overflow-hidden rounded-lg border border-slate-200 bg-white">
          <div className="flex flex-wrap items-center justify-between gap-2 border-b border-slate-200 px-5 py-3.5">
            <div>
              <h3 className="text-sm font-semibold text-slate-900">
                Alternate trains from {alternates.origin_code} to {alternates.destination_code} (NTES)
              </h3>
              <p className="text-xs text-slate-500">
                Ordered earliest after Train 1 arrives ({formatTime(alternates.first_train_expected_arrival)}). Needs ~{alternates.required_transfer_minutes.toFixed(0)}m to transfer.
              </p>
            </div>
            <button
              type="button"
              onClick={() => setAlternates(null)}
              className="text-xs text-slate-500 hover:text-slate-900"
            >
              Hide
            </button>
          </div>

          {(alternates.trains ?? []).length === 0 ? (
            <div className="p-5 text-xs text-slate-500">
              No later trains found on NTES for {alternates.origin_code} → {alternates.destination_code}.
            </div>
          ) : (
            <div className="divide-y divide-slate-200 text-xs">
              {(alternates.trains ?? []).map((tr) => (
                <div
                  key={`${tr.train_number}-${tr.departure_time_text}`}
                  className="grid gap-2 px-5 py-3.5 sm:grid-cols-4 sm:items-center"
                >
                  <div className="sm:col-span-2">
                    <div className="flex flex-wrap items-center gap-2">
                      <span className="font-semibold text-slate-900">
                        #{tr.train_number} {tr.train_name}
                      </span>
                      {tr.is_next_day && (
                        <span className="rounded bg-slate-100 px-1.5 py-0.5 text-[10px] font-medium text-slate-700">
                          Next day
                        </span>
                      )}
                      <span
                        className={`rounded px-1.5 py-0.5 text-[10px] font-semibold ${
                          tr.can_make_transfer
                            ? 'bg-emerald-100 text-emerald-800'
                            : 'bg-amber-100 text-amber-800'
                        }`}
                      >
                        {tr.can_make_transfer ? 'Catchable' : 'Tight transfer'}
                      </span>
                    </div>
                    <p className="mt-0.5 text-slate-500">
                      {tr.schedule_info}
                      {tr.classes ? ` · ${tr.classes}` : ''}
                    </p>
                  </div>

                  <div className="tabular-nums">
                    <p className="font-semibold text-slate-900">
                      {tr.departure_time_text} → {tr.arrival_time_text}
                    </p>
                    <p className="text-slate-500">{tr.duration}</p>
                  </div>

                  <div className="tabular-nums sm:text-right">
                    <p className="font-semibold text-slate-900">
                      +{tr.minutes_after_arrival} min
                    </p>
                    <p className="text-slate-500">after Train 1 arrives</p>
                  </div>
                </div>
              ))}
            </div>
          )}
        </div>
      )}

      {/* Journey Breakdown Table */}
      <div className="overflow-hidden rounded-lg border border-slate-200 bg-white">
        <div className="border-b border-slate-200 px-5 py-3.5">
          <h2 className="text-sm font-semibold text-slate-900">{journey.title}</h2>
          <p className="text-xs text-slate-500">
            Scheduled connection window: {risk.scheduled_connection_minutes.toFixed(0)} min ·
            Actual available: {risk.actual_available_minutes.toFixed(1)} min
          </p>
        </div>

        <div className="divide-y divide-slate-200 text-sm">
          {/* Leg 1 */}
          <div className="grid gap-2 px-5 py-4 sm:grid-cols-4 sm:items-center">
            <div className="sm:col-span-2">
              <p className="text-xs font-medium text-slate-500">First train · #{leg1.train_number}</p>
              <p className="font-medium text-slate-900">{leg1.train_name}</p>
              <p className="text-xs text-slate-500">
                {leg1.source_code} → {leg1.destination_code}
              </p>
            </div>
            <div className="tabular-nums">
              <p className="text-xs text-slate-500">Arrival</p>
              <p className="font-medium text-slate-900">
                {formatTime(risk.first_train_expected_arrival)}{' '}
                <span className="text-xs font-normal text-slate-500">
                  (sched {formatTime(leg1.scheduled_arrival)})
                </span>
              </p>
            </div>
            <div className="tabular-nums sm:text-right">
              <p className="text-xs text-slate-500">Status</p>
              <p className="font-medium text-slate-900">
                {delayMin > 0 ? `+${delayMin} min late` : delayMin < 0 ? `${delayMin} min early` : 'On time'} · Plat{' '}
                {risk.transfer.from_platform}
              </p>
            </div>
          </div>

          {/* Transfer Step */}
          <div className="grid gap-2 bg-slate-50/70 px-5 py-4 sm:grid-cols-4 sm:items-center">
            <div className="sm:col-span-2">
              <p className="text-xs font-medium text-slate-500">
                Platform transfer at {risk.transfer.station_code}
              </p>
              <p className="font-medium text-slate-900">
                Platform {risk.transfer.from_platform} → Platform {risk.transfer.to_platform}
              </p>
              <p className="text-xs text-slate-500">{risk.transfer.transfer_explanation}</p>
            </div>
            <div className="tabular-nums">
              <p className="text-xs text-slate-500">Required time</p>
              <p className="font-medium text-slate-900">
                {risk.transfer.adjusted_transfer_minutes.toFixed(0)}m walk +{' '}
                {risk.transfer.safety_buffer_minutes.toFixed(0)}m buffer ={' '}
                {risk.transfer.total_required_minutes.toFixed(0)}m
              </p>
            </div>
            <div className="tabular-nums sm:text-right">
              <p className="text-xs text-slate-500">Net margin</p>
              <p
                className={`font-semibold ${
                  marginPositive ? 'text-emerald-700' : 'text-red-700'
                }`}
              >
                {marginPositive ? '+' : ''}
                {risk.connection_margin_minutes.toFixed(1)} min
              </p>
            </div>
          </div>

          {/* Leg 2 */}
          <div className="grid gap-2 px-5 py-4 sm:grid-cols-4 sm:items-center">
            <div className="sm:col-span-2">
              <p className="text-xs font-medium text-slate-500">Connecting train · #{leg2.train_number}</p>
              <p className="font-medium text-slate-900">{leg2.train_name}</p>
              <p className="text-xs text-slate-500">
                {leg2.source_code} → {leg2.destination_code}
              </p>
            </div>
            <div className="tabular-nums">
              <p className="text-xs text-slate-500">Departure</p>
              <p className="font-medium text-slate-900">{formatTime(leg2.scheduled_departure)}</p>
            </div>
            <div className="tabular-nums sm:text-right">
              <p className="text-xs text-slate-500">Platform</p>
              <p className="font-medium text-slate-900">Platform {risk.transfer.to_platform}</p>
            </div>
          </div>
        </div>
      </div>
    </div>
  );
};
