import React, { useEffect, useState } from 'react';
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { api } from '../api/client';
import type { LayoutFeedbackInput, StationLayout } from '../types/fogmode';

interface Props {
  defaultStationCode: string;
  defaultStationName?: string;
  fromPlatform?: string;
  toPlatform?: string;
  onCreateMapClick: (stationCode: string, stationName?: string) => void;
}

export const StationPlatformMap: React.FC<Props> = ({
  defaultStationCode,
  defaultStationName,
  fromPlatform,
  toPlatform,
  onCreateMapClick,
}) => {
  const queryClient = useQueryClient();
  const [stationCode, setStationCode] = useState(defaultStationCode.toUpperCase());
  const [customCodeInput, setCustomCodeInput] = useState(defaultStationCode.toUpperCase());
  const [feedbackStep, setFeedbackStep] = useState<'idle' | 'flagging' | 'submitted'>('idle');
  const [feedbackStatus, setFeedbackStatus] = useState<'accurate' | 'incorrect' | null>(null);
  const [flagComment, setFlagComment] = useState('');

  useEffect(() => {
    const upper = defaultStationCode.toUpperCase();
    setStationCode(upper);
    setCustomCodeInput(upper);
    setFeedbackStep('idle');
    setFeedbackStatus(null);
    setFlagComment('');
  }, [defaultStationCode]);

  const layoutsListQuery = useQuery({
    queryKey: ['station-layouts'],
    queryFn: api.listStationLayouts,
  });

  const layoutQuery = useQuery({
    queryKey: ['station-layout', stationCode],
    queryFn: async (): Promise<StationLayout | null> => {
      try {
        return await api.getStationLayout(stationCode);
      } catch {
        return null;
      }
    },
    enabled: Boolean(stationCode),
  });

  const feedbackMutation = useMutation({
    mutationFn: ({ code, input }: { code: string; input: LayoutFeedbackInput }) =>
      api.submitLayoutFeedback(code, input),
    onSuccess: (updated, vars) => {
      queryClient.setQueryData(['station-layout', updated.station_code], updated);
      setFeedbackStep('submitted');
      setFeedbackStatus(vars.input.accurate ? 'accurate' : 'incorrect');
      setFlagComment('');
    },
  });

  const layout = layoutQuery.data;
  const blocks = layout?.blocks ?? [];
  const isInterchangeStation = stationCode === defaultStationCode.toUpperCase();
  const savedCodes = (layoutsListQuery.data?.layouts ?? []).map((l) => l.station_code);

  const handleOpenStation = (code: string) => {
    const clean = code.trim().toUpperCase();
    if (!clean) return;
    setStationCode(clean);
    setCustomCodeInput(clean);
    setFeedbackStep('idle');
    setFeedbackStatus(null);
    setFlagComment('');
  };

  const canvasW = layout?.canvas_width || 720;
  const canvasH = layout?.canvas_height || 380;

  const fromBlock =
    layout && isInterchangeStation && fromPlatform && fromPlatform !== 'TBD'
      ? blocks.find(
          (b) =>
            b.kind === 'platform' &&
            b.platform_number.trim().toLowerCase() === fromPlatform.trim().toLowerCase()
        )
      : undefined;

  const toBlock =
    layout && isInterchangeStation && toPlatform && toPlatform !== 'TBD'
      ? blocks.find(
          (b) =>
            b.kind === 'platform' &&
            b.platform_number.trim().toLowerCase() === toPlatform.trim().toLowerCase()
        )
      : undefined;

  const confirmedCount = layout?.confirmed_count ?? 0;
  const incorrectCount = layout?.incorrect_count ?? 0;
  const flaggedAsInaccurate = incorrectCount > confirmedCount;

  return (
    <div className="rounded-lg border border-slate-200 bg-white p-5">
      <div className="flex flex-wrap items-center justify-between gap-3">
        <div>
          <div className="flex flex-wrap items-center gap-2">
            <h3 className="text-sm font-semibold text-slate-900">
              Station platform map · {stationCode}
            </h3>
            {layout && (confirmedCount > 0 || incorrectCount > 0) && (
              <span
                className={`rounded px-2 py-0.5 text-[11px] font-medium ${
                  flaggedAsInaccurate
                    ? 'bg-amber-100 text-amber-800'
                    : 'bg-emerald-100 text-emerald-800'
                }`}
              >
                {flaggedAsInaccurate
                  ? `Flagged inaccurate (${incorrectCount})`
                  : `Verified accurate (${confirmedCount})`}
              </span>
            )}
          </div>
          <p className="text-xs text-slate-500">
            {layout?.station_name ||
              (isInterchangeStation ? defaultStationName : stationCode) ||
              stationCode}
            {isInterchangeStation && fromPlatform && toPlatform
              ? ` · Arrival: PF ${fromPlatform} → Departure: PF ${toPlatform}`
              : ''}
          </p>
        </div>

        <div className="flex flex-wrap items-center gap-2 text-xs">
          {savedCodes.length > 0 && (
            <select
              value={savedCodes.includes(stationCode) ? stationCode : ''}
              onChange={(e) => e.target.value && handleOpenStation(e.target.value)}
              className="rounded-md border border-slate-300 bg-white px-2.5 py-1.5 text-xs text-slate-800"
            >
              <option value="" disabled>
                Saved maps ({savedCodes.length})
              </option>
              {savedCodes.map((c) => (
                <option key={c} value={c}>
                  {c}
                </option>
              ))}
            </select>
          )}

          <form
            onSubmit={(e) => {
              e.preventDefault();
              handleOpenStation(customCodeInput);
            }}
            className="flex items-center gap-1"
          >
            <input
              type="text"
              value={customCodeInput}
              onChange={(e) => setCustomCodeInput(e.target.value.toUpperCase())}
              placeholder="Station code"
              className="w-24 rounded-md border border-slate-300 px-2 py-1.5 text-xs uppercase text-slate-900"
            />
            <button
              type="submit"
              className="rounded-md border border-slate-300 bg-white px-2.5 py-1.5 font-medium text-slate-700 hover:bg-slate-50"
            >
              View
            </button>
          </form>
        </div>
      </div>

      {layoutQuery.isLoading ? (
        <div className="mt-3 rounded-md border border-slate-200 bg-slate-50/50 p-8 text-center text-xs text-slate-500">
          Checking for station map...
        </div>
      ) : !layout || blocks.length === 0 ? (
        <div className="mt-3 rounded-md border border-dashed border-slate-300 bg-slate-50/50 p-8 text-center">
          <p className="text-sm font-medium text-slate-800">
            No station map exists for {stationCode}
          </p>
          <p className="mt-1 text-xs text-slate-500">
            No user has created a platform layout for this station yet.
          </p>
          <button
            type="button"
            onClick={() =>
              onCreateMapClick(
                stationCode,
                isInterchangeStation ? defaultStationName : undefined
              )
            }
            className="mt-3 rounded-md bg-slate-900 px-3.5 py-2 text-xs font-semibold text-white hover:bg-slate-800"
          >
            Create platform map
          </button>
        </div>
      ) : (
        <>
          <div className="mt-3 overflow-x-auto">
            <div className="relative aspect-[720/380] w-full min-w-[560px] overflow-hidden rounded-md border border-slate-200 bg-slate-50/50">
              {blocks.map((block) => {
                const leftPct = (block.x / canvasW) * 100;
                const topPct = (block.y / canvasH) * 100;
                const widthPct = (block.width / canvasW) * 100;
                const heightPct = (block.height / canvasH) * 100;

                const isFrom =
                  isInterchangeStation &&
                  block.kind === 'platform' &&
                  fromPlatform &&
                  block.platform_number.trim().toLowerCase() ===
                    fromPlatform.trim().toLowerCase();
                const isTo =
                  isInterchangeStation &&
                  block.kind === 'platform' &&
                  toPlatform &&
                  block.platform_number.trim().toLowerCase() ===
                    toPlatform.trim().toLowerCase();

                const isWalkway =
                  block.kind === 'footbridge' || block.kind === 'underpass';

                let boxStyle = 'border-slate-400 bg-white text-slate-900 z-0';
                if (isFrom && isTo) {
                  boxStyle = 'border-blue-700 bg-blue-50 text-blue-950 z-10';
                } else if (isFrom) {
                  boxStyle = 'border-blue-600 bg-blue-50 text-blue-950 z-10';
                } else if (isTo) {
                  boxStyle = 'border-emerald-600 bg-emerald-50 text-emerald-950 z-10';
                } else if (block.kind === 'footbridge') {
                  boxStyle =
                    'border-amber-500 border-dashed bg-amber-50/85 text-amber-950 z-20';
                } else if (block.kind === 'underpass') {
                  boxStyle =
                    'border-slate-500 border-dashed bg-slate-200/80 text-slate-800 z-20';
                } else if (block.kind === 'entrance') {
                  boxStyle = 'border-slate-500 bg-slate-100 text-slate-800 z-10';
                }

                return (
                  <div
                    key={block.id}
                    style={{
                      left: `${leftPct}%`,
                      top: `${topPct}%`,
                      width: `${widthPct}%`,
                      height: `${heightPct}%`,
                    }}
                    className={`absolute flex items-center justify-between rounded border-2 px-2.5 py-1 text-xs ${boxStyle}`}
                  >
                    {isWalkway ? (
                      <div className="flex h-full w-full items-center justify-center overflow-hidden text-center text-[10px] font-semibold leading-tight">
                        <span>{block.label || block.platform_number}</span>
                      </div>
                    ) : (
                      <>
                        <div className="flex items-center gap-2 truncate">
                          <span className="font-bold tabular-nums">
                            {block.kind === 'platform'
                              ? `PF ${block.platform_number}`
                              : block.platform_number}
                          </span>
                          {block.label && (
                            <span className="truncate text-[11px] opacity-75">
                              {block.label}
                            </span>
                          )}
                        </div>
                        <div className="flex shrink-0 items-center gap-1">
                          {isFrom && (
                            <span className="rounded bg-blue-600 px-1.5 py-0.5 text-[10px] font-semibold text-white">
                              Train 1 arrives
                            </span>
                          )}
                          {isTo && (
                            <span className="rounded bg-emerald-600 px-1.5 py-0.5 text-[10px] font-semibold text-white">
                              Train 2 departs
                            </span>
                          )}
                        </div>
                      </>
                    )}
                  </div>
                );
              })}

              {fromBlock && toBlock && fromBlock.id !== toBlock.id && (
                <svg
                  viewBox={`0 0 ${canvasW} ${canvasH}`}
                  className="pointer-events-none absolute inset-0 z-30 h-full w-full"
                >
                  <defs>
                    <marker
                      id="nav-arrow"
                      markerWidth="8"
                      markerHeight="8"
                      refX="6"
                      refY="3"
                      orient="auto"
                    >
                      <path d="M0,0 L0,6 L6,3 z" fill="#0f172a" />
                    </marker>
                  </defs>
                  <line
                    x1={fromBlock.x + fromBlock.width * 0.72}
                    y1={fromBlock.y + fromBlock.height / 2}
                    x2={toBlock.x + toBlock.width * 0.72}
                    y2={toBlock.y + toBlock.height / 2}
                    stroke="#0f172a"
                    strokeWidth="2.5"
                    strokeDasharray="6 4"
                    markerEnd="url(#nav-arrow)"
                  />
                </svg>
              )}
            </div>
          </div>

          <div className="mt-2.5 flex flex-wrap items-center justify-between gap-2 text-xs text-slate-500">
            <span>{layout.notes || 'User-created station platform layout.'}</span>
            <button
              type="button"
              onClick={() => onCreateMapClick(layout.station_code, layout.station_name)}
              className="font-medium text-slate-700 underline underline-offset-2 hover:text-slate-900"
            >
              Update this map
            </button>
          </div>

          {/* Map Accuracy Verification Prompt */}
          <div className="mt-3 border-t border-slate-200 pt-3 text-xs">
            {feedbackStep === 'submitted' ? (
              <div className="flex flex-wrap items-center justify-between gap-2 text-slate-700">
                <span>
                  {feedbackStatus === 'accurate'
                    ? `Thanks for confirming! (${confirmedCount} confirmed, ${incorrectCount} flagged)`
                    : `Thanks — feedback recorded (${confirmedCount} confirmed, ${incorrectCount} flagged).`}
                </span>
                {feedbackStatus === 'incorrect' && (
                  <button
                    type="button"
                    onClick={() => onCreateMapClick(layout.station_code, layout.station_name)}
                    className="font-semibold text-slate-900 underline underline-offset-2"
                  >
                    Fix this map now →
                  </button>
                )}
              </div>
            ) : feedbackStep === 'flagging' ? (
              <form
                onSubmit={(e) => {
                  e.preventDefault();
                  feedbackMutation.mutate({
                    code: layout.station_code,
                    input: { accurate: false, comment: flagComment },
                  });
                }}
                className="space-y-2"
              >
                <p className="font-medium text-slate-800">
                  What is incorrect in this map? (optional)
                </p>
                <div className="flex flex-wrap items-center gap-2">
                  <input
                    type="text"
                    value={flagComment}
                    onChange={(e) => setFlagComment(e.target.value)}
                    placeholder="e.g. Platform 4 & 5 are on the other side of footbridge"
                    className="min-w-[220px] flex-1 rounded-md border border-slate-300 px-2.5 py-1.5 text-xs text-slate-900"
                  />
                  <button
                    type="submit"
                    disabled={feedbackMutation.isPending}
                    className="rounded-md bg-slate-900 px-3 py-1.5 font-semibold text-white hover:bg-slate-800 disabled:opacity-50"
                  >
                    {feedbackMutation.isPending ? 'Submitting...' : 'Submit'}
                  </button>
                  <button
                    type="button"
                    onClick={() => setFeedbackStep('idle')}
                    className="rounded-md border border-slate-300 px-3 py-1.5 text-slate-700 hover:bg-slate-50"
                  >
                    Cancel
                  </button>
                </div>
              </form>
            ) : (
              <div className="flex flex-wrap items-center justify-between gap-2">
                <span className="font-medium text-slate-700">
                  Is the platform map shown correct?
                </span>
                <div className="flex items-center gap-2">
                  <button
                    type="button"
                    disabled={feedbackMutation.isPending}
                    onClick={() =>
                      feedbackMutation.mutate({
                        code: layout.station_code,
                        input: { accurate: true },
                      })
                    }
                    className="rounded-md border border-slate-300 bg-white px-3 py-1 font-medium text-slate-800 hover:bg-slate-50 disabled:opacity-50"
                  >
                    Yes
                  </button>
                  <button
                    type="button"
                    disabled={feedbackMutation.isPending}
                    onClick={() => setFeedbackStep('flagging')}
                    className="rounded-md border border-slate-300 bg-white px-3 py-1 font-medium text-slate-800 hover:bg-slate-50 disabled:opacity-50"
                  >
                    No
                  </button>
                </div>
              </div>
            )}

            {(layout.feedback_notes ?? []).length > 0 && (
              <p className="mt-2 text-[11px] text-slate-500">
                Latest reported issue: &ldquo;{layout.feedback_notes![0]}&rdquo;
              </p>
            )}
          </div>
        </>
      )}
    </div>
  );
};
