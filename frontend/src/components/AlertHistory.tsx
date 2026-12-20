import React from 'react';
import type { AlertNotification } from '../types/fogmode';

interface Props {
  notifications: AlertNotification[];
  hysteresisDecision: string;
}

function formatTime(iso: string): string {
  return new Date(iso).toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' });
}

export const AlertHistory: React.FC<Props> = ({ notifications, hysteresisDecision }) => {
  const items = notifications ?? [];
  return (
    <div className="rounded-lg border border-slate-200 bg-white p-5">
      <div className="flex flex-wrap items-baseline justify-between gap-2">
        <h3 className="text-sm font-semibold text-slate-900">Alert history</h3>
        <span className="text-xs text-slate-500">{hysteresisDecision}</span>
      </div>

      {items.length === 0 ? (
        <p className="mt-3 text-xs text-slate-500">
          No threshold alerts triggered yet. Alerts are recorded only when miss risk crosses a
          threshold and clears hysteresis checks.
        </p>
      ) : (
        <ul className="mt-3 divide-y divide-slate-200 text-xs">
          {items.map((n) => (
            <li key={n.id} className="py-3 first:pt-0 last:pb-0">
              <div className="flex items-center justify-between gap-2">
                <span className="font-semibold text-slate-900">{n.title}</span>
                <span className="tabular-nums text-slate-500">{formatTime(n.sent_at)}</span>
              </div>
              <p className="mt-1 text-slate-700">{n.message}</p>
              <p className="mt-1 text-[11px] text-slate-500">{n.hysteresis_note}</p>
            </li>
          ))}
        </ul>
      )}
    </div>
  );
};
