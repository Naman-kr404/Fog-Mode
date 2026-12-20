import React, { useEffect, useRef, useState } from 'react';
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { api } from '../api/client';
import type { BlockKind, PlatformBlock, StationLayout } from '../types/fogmode';

interface Props {
  open: boolean;
  initialStationCode?: string;
  initialStationName?: string;
  onClose: () => void;
  onSaved?: (layout: StationLayout) => void;
}

const CANVAS_W = 720;
const CANVAS_H = 380;
const GRID_STEP = 10;

function snap(val: number, max: number): number {
  const rounded = Math.round(val / GRID_STEP) * GRID_STEP;
  return Math.max(0, Math.min(max, rounded));
}

function nextPlatformNumber(blocks: PlatformBlock[]): string {
  let maxNum = 0;
  for (const b of blocks) {
    if (b.kind !== 'platform') continue;
    const n = parseInt(b.platform_number, 10);
    if (!Number.isNaN(n) && n > maxNum) {
      maxNum = n;
    }
  }
  return String(maxNum + 1);
}

function makeEmptyLayout(code: string, name?: string): StationLayout {
  return {
    station_code: code.toUpperCase(),
    station_name: name || code.toUpperCase(),
    canvas_width: CANVAS_W,
    canvas_height: CANVAS_H,
    notes: '',
    blocks: [],
  };
}

export const PlatformMapModal: React.FC<Props> = ({
  open,
  initialStationCode,
  initialStationName,
  onClose,
  onSaved,
}) => {
  const queryClient = useQueryClient();
  const [stationCode, setStationCode] = useState((initialStationCode || 'JTJ').toUpperCase());
  const [stationInput, setStationInput] = useState((initialStationCode || 'JTJ').toUpperCase());
  const [draft, setDraft] = useState<StationLayout>(
    makeEmptyLayout(initialStationCode || 'JTJ', initialStationName)
  );
  const [selectedBlockId, setSelectedBlockId] = useState<string | null>(null);
  const [errorMsg, setErrorMsg] = useState<string | null>(null);

  const canvasRef = useRef<HTMLDivElement | null>(null);
  const dragRef = useRef<{
    blockId: string;
    startClientX: number;
    startClientY: number;
    origX: number;
    origY: number;
  } | null>(null);

  useEffect(() => {
    if (!open) return;
    const code = (initialStationCode || 'JTJ').toUpperCase();
    setStationCode(code);
    setStationInput(code);
    setSelectedBlockId(null);
    setErrorMsg(null);
  }, [open, initialStationCode]);

  const stationsQuery = useQuery({
    queryKey: ['stations'],
    queryFn: api.listStations,
    enabled: open,
  });

  const existingLayoutQuery = useQuery({
    queryKey: ['station-layout', stationCode],
    queryFn: async (): Promise<StationLayout | null> => {
      try {
        return await api.getStationLayout(stationCode);
      } catch {
        return null;
      }
    },
    enabled: open && Boolean(stationCode),
  });

  useEffect(() => {
    if (!open) return;
    if (existingLayoutQuery.data) {
      setDraft({
        ...existingLayoutQuery.data,
        blocks: existingLayoutQuery.data.blocks ?? [],
      });
    } else {
      const known = stationsQuery.data?.stations.find((s) => s.code === stationCode);
      setDraft(
        makeEmptyLayout(
          stationCode,
          known?.name ??
            (stationCode === initialStationCode?.toUpperCase() ? initialStationName : stationCode)
        )
      );
    }
    setSelectedBlockId(null);
  }, [
    open,
    existingLayoutQuery.data,
    stationCode,
    stationsQuery.data,
    initialStationCode,
    initialStationName,
  ]);

  const saveMutation = useMutation({
    mutationFn: (layout: StationLayout) => api.saveStationLayout(layout.station_code, layout),
    onSuccess: (saved) => {
      queryClient.setQueryData(['station-layout', saved.station_code], saved);
      void queryClient.invalidateQueries({ queryKey: ['station-layouts'] });
      onSaved?.(saved);
      onClose();
    },
    onError: (err) => {
      setErrorMsg(err instanceof Error ? err.message : 'Failed to save platform map');
    },
  });

  if (!open) return null;

  const handleLoadStation = (code: string) => {
    const clean = code.trim().toUpperCase();
    if (!clean) return;
    setStationCode(clean);
    setStationInput(clean);
    setErrorMsg(null);
  };

  const addBlock = (kind: BlockKind) => {
    setErrorMsg(null);
    const count = draft.blocks.length;
    const isWalkway = kind === 'footbridge' || kind === 'underpass';
    const newBlock: PlatformBlock = {
      id: `blk-${Date.now()}-${Math.random().toString(36).slice(2, 6)}`,
      kind,
      platform_number:
        kind === 'platform'
          ? nextPlatformNumber(draft.blocks)
          : kind === 'footbridge'
          ? 'FOB'
          : kind === 'underpass'
          ? 'SUB'
          : 'ENT',
      label:
        kind === 'footbridge'
          ? 'Foot Overbridge'
          : kind === 'underpass'
          ? 'Underpass'
          : kind === 'entrance'
          ? 'Station Entrance'
          : '',
      x: isWalkway ? 260 : 60,
      y: isWalkway ? 30 : Math.min(310, 40 + (count % 6) * 52),
      width: isWalkway ? 44 : 340,
      height: isWalkway ? 300 : 42,
    };
    setDraft((prev) => ({
      ...prev,
      blocks: [...prev.blocks, newBlock],
    }));
    setSelectedBlockId(newBlock.id);
  };

  const updateSelectedBlock = (patch: Partial<PlatformBlock>) => {
    if (!selectedBlockId) return;
    setDraft((prev) => ({
      ...prev,
      blocks: prev.blocks.map((b) => (b.id === selectedBlockId ? { ...b, ...patch } : b)),
    }));
  };

  const deleteSelectedBlock = () => {
    if (!selectedBlockId) return;
    setDraft((prev) => ({
      ...prev,
      blocks: prev.blocks.filter((b) => b.id !== selectedBlockId),
    }));
    setSelectedBlockId(null);
  };

  const rotateSelectedBlock = () => {
    const blk = draft.blocks.find((b) => b.id === selectedBlockId);
    if (!blk) return;
    updateSelectedBlock({
      width: blk.height,
      height: blk.width,
    });
  };

  const handlePointerDown = (e: React.PointerEvent, block: PlatformBlock) => {
    e.stopPropagation();
    (e.currentTarget as HTMLElement).setPointerCapture(e.pointerId);
    setSelectedBlockId(block.id);
    dragRef.current = {
      blockId: block.id,
      startClientX: e.clientX,
      startClientY: e.clientY,
      origX: block.x,
      origY: block.y,
    };
  };

  const handlePointerMove = (e: React.PointerEvent) => {
    const drag = dragRef.current;
    const canvas = canvasRef.current;
    if (!drag || !canvas) return;

    const rect = canvas.getBoundingClientRect();
    const scaleX = CANVAS_W / rect.width;
    const scaleY = CANVAS_H / rect.height;

    const dx = (e.clientX - drag.startClientX) * scaleX;
    const dy = (e.clientY - drag.startClientY) * scaleY;

    setDraft((prev) => ({
      ...prev,
      blocks: prev.blocks.map((b) => {
        if (b.id !== drag.blockId) return b;
        return {
          ...b,
          x: snap(drag.origX + dx, CANVAS_W - b.width),
          y: snap(drag.origY + dy, CANVAS_H - b.height),
        };
      }),
    }));
  };

  const handlePointerUp = () => {
    dragRef.current = null;
  };

  const selectedBlock = draft.blocks.find((b) => b.id === selectedBlockId) ?? null;

  return (
    <div className="fixed inset-0 z-50 flex items-center justify-center bg-slate-900/40 p-4">
      <div className="max-h-[92vh] w-full max-w-4xl overflow-y-auto rounded-lg border border-slate-200 bg-white p-6 shadow-lg">
        <div className="mb-4 flex items-start justify-between gap-4">
          <div>
            <h2 className="text-base font-semibold text-slate-900">Create platform map</h2>
            <p className="text-xs text-slate-500">
              Add rectangular platform boxes, drag them into position, and set their platform numbers so travellers can navigate the station.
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

        {/* Station Code & Name Selector */}
        <div className="grid gap-3 rounded-md border border-slate-200 bg-slate-50 p-3 text-xs sm:grid-cols-3">
          <form
            onSubmit={(e) => {
              e.preventDefault();
              handleLoadStation(stationInput);
            }}
            className="flex items-end gap-1.5"
          >
            <label className="flex-1 font-medium text-slate-700">
              Station code
              <input
                type="text"
                list="map-station-codes"
                value={stationInput}
                onChange={(e) => setStationInput(e.target.value.toUpperCase())}
                placeholder="e.g. JTJ"
                className="mt-1 w-full rounded border border-slate-300 bg-white px-2.5 py-1.5 text-sm uppercase text-slate-900"
              />
            </label>
            <button
              type="submit"
              className="rounded border border-slate-300 bg-white px-3 py-1.5 text-xs font-medium text-slate-800 hover:bg-slate-100"
            >
              Load
            </button>
          </form>

          <label className="font-medium text-slate-700 sm:col-span-2">
            Station name
            <input
              type="text"
              value={draft.station_name}
              onChange={(e) => setDraft({ ...draft, station_name: e.target.value })}
              placeholder="e.g. Jolarpettai Junction"
              className="mt-1 w-full rounded border border-slate-300 bg-white px-2.5 py-1.5 text-sm text-slate-900"
            />
          </label>

          <datalist id="map-station-codes">
            {(stationsQuery.data?.stations ?? []).map((st) => (
              <option key={st.code} value={st.code}>
                {st.name}
              </option>
            ))}
          </datalist>
        </div>

        {/* Add Elements Toolbar */}
        <div className="mt-3 flex flex-wrap items-center justify-between gap-2 text-xs">
          <div className="flex flex-wrap items-center gap-1.5">
            <button
              type="button"
              onClick={() => addBlock('platform')}
              className="rounded border border-slate-300 bg-white px-3 py-1.5 font-medium text-slate-800 hover:bg-slate-50"
            >
              + Platform box
            </button>
            <button
              type="button"
              onClick={() => addBlock('footbridge')}
              className="rounded border border-slate-300 bg-white px-3 py-1.5 font-medium text-slate-800 hover:bg-slate-50"
            >
              + Footbridge
            </button>
            <button
              type="button"
              onClick={() => addBlock('underpass')}
              className="rounded border border-slate-300 bg-white px-3 py-1.5 font-medium text-slate-800 hover:bg-slate-50"
            >
              + Underpass
            </button>
            <button
              type="button"
              onClick={() => addBlock('entrance')}
              className="rounded border border-slate-300 bg-white px-3 py-1.5 font-medium text-slate-800 hover:bg-slate-50"
            >
              + Entrance
            </button>
          </div>
          <span className="text-slate-500">
            Drag boxes to position · Click a box to number or resize
          </span>
        </div>

        {/* Draggable Canvas */}
        <div className="mt-3 overflow-x-auto">
          <div
            ref={canvasRef}
            onClick={() => setSelectedBlockId(null)}
            onPointerMove={handlePointerMove}
            onPointerUp={handlePointerUp}
            onPointerCancel={handlePointerUp}
            style={{
              backgroundImage:
                'linear-gradient(to right, #eef2f6 1px, transparent 1px), linear-gradient(to bottom, #eef2f6 1px, transparent 1px)',
              backgroundSize: '20px 20px',
            }}
            className="relative aspect-[720/380] w-full min-w-[580px] select-none overflow-hidden rounded-md border border-slate-300 bg-slate-50/40"
          >
            {draft.blocks.length === 0 && (
              <div className="flex h-full items-center justify-center text-xs text-slate-500">
                Click &ldquo;+ Platform box&rdquo; above to add rectangular platforms for {stationCode}.
              </div>
            )}

            {draft.blocks.map((block) => {
              const leftPct = (block.x / CANVAS_W) * 100;
              const topPct = (block.y / CANVAS_H) * 100;
              const widthPct = (block.width / CANVAS_W) * 100;
              const heightPct = (block.height / CANVAS_H) * 100;
              const isSelected = block.id === selectedBlockId;
              const isWalkway = block.kind === 'footbridge' || block.kind === 'underpass';

              let boxStyle = 'border-slate-500 bg-white text-slate-900 z-0';
              if (block.kind === 'footbridge') {
                boxStyle = 'border-amber-500 border-dashed bg-amber-50/85 text-amber-950 z-20';
              } else if (block.kind === 'underpass') {
                boxStyle = 'border-slate-500 border-dashed bg-slate-200/80 text-slate-800 z-20';
              } else if (block.kind === 'entrance') {
                boxStyle = 'border-slate-500 bg-slate-100 text-slate-800 z-10';
              }

              return (
                <div
                  key={block.id}
                  onPointerDown={(e) => handlePointerDown(e, block)}
                  onClick={(e) => {
                    e.stopPropagation();
                    setSelectedBlockId(block.id);
                  }}
                  style={{
                    left: `${leftPct}%`,
                    top: `${topPct}%`,
                    width: `${widthPct}%`,
                    height: `${heightPct}%`,
                  }}
                  className={`absolute flex cursor-grab items-center justify-between rounded border-2 px-2.5 py-1 text-xs active:cursor-grabbing ${boxStyle} ${
                    isSelected ? 'ring-2 ring-slate-900 ring-offset-1' : ''
                  }`}
                >
                  {isWalkway ? (
                    <div className="flex h-full w-full items-center justify-center overflow-hidden text-center text-[10px] font-semibold leading-tight">
                      <span>{block.label || block.platform_number}</span>
                    </div>
                  ) : (
                    <div className="flex items-center gap-2 truncate">
                      <span className="font-bold tabular-nums">
                        {block.kind === 'platform'
                          ? `PF ${block.platform_number}`
                          : block.platform_number}
                      </span>
                      {block.label && (
                        <span className="truncate text-[11px] opacity-75">{block.label}</span>
                      )}
                    </div>
                  )}
                </div>
              );
            })}
          </div>
        </div>

        {/* Selected Box Controls */}
        {selectedBlock && (
          <div className="mt-3 rounded-md border border-slate-200 bg-slate-50 p-3 text-xs">
            <div className="flex flex-wrap items-end gap-3">
              <label className="font-medium text-slate-700">
                {selectedBlock.kind === 'platform' ? 'Platform number' : 'Short code'}
                <input
                  type="text"
                  value={selectedBlock.platform_number}
                  onChange={(e) => updateSelectedBlock({ platform_number: e.target.value })}
                  className="mt-1 block w-28 rounded border border-slate-300 bg-white px-2 py-1 text-sm text-slate-900"
                />
              </label>

              <label className="flex-1 font-medium text-slate-700">
                Label / note
                <input
                  type="text"
                  value={selectedBlock.label ?? ''}
                  onChange={(e) => updateSelectedBlock({ label: e.target.value })}
                  placeholder="e.g. Main Concourse"
                  className="mt-1 block w-full min-w-[140px] rounded border border-slate-300 bg-white px-2 py-1 text-sm text-slate-900"
                />
              </label>

              <label className="font-medium text-slate-700">
                Width
                <input
                  type="number"
                  min={30}
                  max={680}
                  step={10}
                  value={selectedBlock.width}
                  onChange={(e) => updateSelectedBlock({ width: Number(e.target.value) })}
                  className="mt-1 block w-20 rounded border border-slate-300 bg-white px-2 py-1 text-sm tabular-nums text-slate-900"
                />
              </label>

              <label className="font-medium text-slate-700">
                Height
                <input
                  type="number"
                  min={24}
                  max={340}
                  step={10}
                  value={selectedBlock.height}
                  onChange={(e) => updateSelectedBlock({ height: Number(e.target.value) })}
                  className="mt-1 block w-20 rounded border border-slate-300 bg-white px-2 py-1 text-sm tabular-nums text-slate-900"
                />
              </label>

              <button
                type="button"
                onClick={rotateSelectedBlock}
                className="rounded border border-slate-300 bg-white px-2.5 py-1.5 font-medium text-slate-700 hover:bg-slate-100"
              >
                Rotate
              </button>

              <button
                type="button"
                onClick={deleteSelectedBlock}
                className="rounded border border-red-200 bg-white px-2.5 py-1.5 font-medium text-red-700 hover:bg-red-50"
              >
                Delete box
              </button>
            </div>
          </div>
        )}

        <label className="mt-3 block text-xs font-medium text-slate-700">
          Navigation note for travellers (optional)
          <input
            type="text"
            value={draft.notes ?? ''}
            onChange={(e) => setDraft({ ...draft, notes: e.target.value })}
            placeholder="e.g. Platforms 4–5 form an island reached via the central footbridge."
            className="mt-1 w-full rounded-md border border-slate-300 px-3 py-1.5 text-xs text-slate-900"
          />
        </label>

        {errorMsg && (
          <p className="mt-2 text-xs text-red-700">{errorMsg}</p>
        )}

        <div className="mt-4 flex justify-end gap-2 border-t border-slate-200 pt-3 text-xs">
          <button
            type="button"
            onClick={onClose}
            className="rounded-md border border-slate-300 px-3.5 py-2 font-medium text-slate-700 hover:bg-slate-50"
          >
            Cancel
          </button>
          <button
            type="button"
            disabled={saveMutation.isPending || draft.blocks.length === 0}
            onClick={() => saveMutation.mutate(draft)}
            className="rounded-md bg-slate-900 px-4 py-2 font-semibold text-white hover:bg-slate-800 disabled:opacity-50"
          >
            {saveMutation.isPending ? 'Saving...' : 'Save platform map'}
          </button>
        </div>
      </div>
    </div>
  );
};
