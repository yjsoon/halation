import { useEffect, useLayoutEffect, useMemo, useRef, useState } from "react";

/** Shorter lists render every row; windowing only pays off on long ones. */
export const REGISTER_WINDOW_MIN_ROWS = 150;
/** Rows kept rendered beyond each edge of the viewport, in pixels. */
const OVERSCAN_PX = 900;
/** The window moves in steps of this many rows, so a scroll re-renders rarely. */
const STEP = 25;
/** Rows rendered before the first measurement, enough for a tall screen. */
const INITIAL_ROWS = 75;
/** A line's height before any row has been measured. */
const DEFAULT_LINE_PX = 40;

export type RegisterWindowSegment =
  | { kind: "rows"; start: number; end: number }
  | { kind: "gap"; key: string; height: number };

interface RegisterWindowItem {
  id: string;
  /** Table rows the item renders: the transaction and its visible split lines. */
  lines: number;
}

/**
 * Renders only the register rows near the viewport, with spacer rows standing
 * in for the rest so the page keeps its full height and scroll position.
 * Heights start as an estimate per line and are replaced by each item's
 * measured height once it has rendered. Pinned items (the row being edited,
 * a linked row, the focused row) always render at their own position.
 */
export function useRegisterWindow(options: {
  items: readonly RegisterWindowItem[];
  pinned: readonly string[];
  /** The rendered height of an item, or null when it is not in the DOM. */
  measure: (id: string) => number | null;
}): {
  segments: RegisterWindowSegment[];
  /** Attach to the leading spacer row: the window is positioned from it. */
  anchorRef: (element: HTMLTableRowElement | null) => void;
} {
  const { items, pinned, measure } = options;
  const enabled = items.length >= REGISTER_WINDOW_MIN_ROWS;
  const anchor = useRef<HTMLTableRowElement | null>(null);
  const measured = useRef(new Map<string, number>());
  const [measureVersion, setMeasureVersion] = useState(0);
  const [range, setRange] = useState({ start: 0, end: INITIAL_ROWS });

  const offsets = useMemo(() => {
    const heights = measured.current;
    let known = 0;
    let knownLines = 0;
    for (const item of items) {
      const height = heights.get(item.id);
      if (height !== undefined) {
        known += height;
        knownLines += item.lines;
      }
    }
    const linePx = knownLines > 0 ? known / knownLines : DEFAULT_LINE_PX;
    const result = new Float64Array(items.length + 1);
    for (let index = 0; index < items.length; index += 1) {
      const item = items[index];
      result[index + 1] = result[index] + (heights.get(item.id) ?? linePx * item.lines);
    }
    return result;
  }, [items, measureVersion]);

  const computeRef = useRef<() => void>(() => {});
  computeRef.current = () => {
    if (!enabled || !anchor.current) return;
    const top = anchor.current.getBoundingClientRect().top;
    const from = -top - OVERSCAN_PX;
    const to = -top + window.innerHeight + OVERSCAN_PX;
    const start = Math.max(0, Math.floor(firstEndingAfter(offsets, from) / STEP) * STEP);
    const end = Math.min(items.length, Math.ceil(firstStartingAfter(offsets, to) / STEP) * STEP);
    setRange((current) => (current.start === start && current.end === end ? current : { start, end }));
  };

  useEffect(() => {
    if (!enabled) return;
    let frame = 0;
    const schedule = () => {
      if (frame) return;
      frame = requestAnimationFrame(() => {
        frame = 0;
        computeRef.current();
      });
    };
    // Capture catches whichever element scrolls, the page or a container.
    document.addEventListener("scroll", schedule, { capture: true, passive: true });
    window.addEventListener("resize", schedule, { passive: true });
    return () => {
      cancelAnimationFrame(frame);
      document.removeEventListener("scroll", schedule, { capture: true });
      window.removeEventListener("resize", schedule);
    };
  }, [enabled]);

  // After every commit: record the heights of what rendered, then place the
  // window from them, before the browser paints.
  useLayoutEffect(() => {
    if (!enabled) return;
    let changed = false;
    for (const segment of segmentsRef.current) {
      if (segment.kind !== "rows") continue;
      for (let index = segment.start; index < segment.end; index += 1) {
        const id = items[index].id;
        const height = measure(id);
        if (!height) continue;
        if (Math.abs((measured.current.get(id) ?? -1) - height) > 0.5) {
          measured.current.set(id, height);
          changed = true;
        }
      }
    }
    if (changed) setMeasureVersion((version) => version + 1);
    computeRef.current();
  });

  const segments = useMemo<RegisterWindowSegment[]>(() => {
    if (!enabled) return [{ kind: "rows", start: 0, end: items.length }];
    const end = Math.min(range.end, items.length);
    const start = Math.min(range.start, end);
    const shown = new Set<number>();
    const pinnedIndexes: number[] = [];
    if (pinned.length) {
      const wanted = new Set(pinned);
      items.forEach((item, index) => {
        if (wanted.has(item.id) && (index < start || index >= end)) pinnedIndexes.push(index);
      });
    }
    for (const index of pinnedIndexes) shown.add(index);
    const runs: Array<[number, number]> = [...pinnedIndexes.map((index) => [index, index + 1] as [number, number])];
    if (end > start) runs.push([start, end]);
    runs.sort((a, b) => a[0] - b[0]);
    const result: RegisterWindowSegment[] = [];
    let cursor = 0;
    for (const [runStart, runEnd] of runs) {
      result.push({ kind: "gap", key: `gap-${result.length}`, height: offsets[runStart] - offsets[cursor] });
      result.push({ kind: "rows", start: runStart, end: runEnd });
      cursor = runEnd;
    }
    result.push({ kind: "gap", key: `gap-${result.length}`, height: offsets[items.length] - offsets[cursor] });
    return result;
  }, [enabled, items, offsets, pinned, range]);
  const segmentsRef = useRef(segments);
  segmentsRef.current = segments;

  const anchorRef = useMemo(() => (element: HTMLTableRowElement | null) => {
    anchor.current = element;
  }, []);
  return { segments, anchorRef };
}

/** The first index whose item ends below `y`. */
function firstEndingAfter(offsets: Float64Array, y: number): number {
  let low = 0;
  let high = offsets.length - 1;
  while (low < high) {
    const mid = (low + high) >> 1;
    if (offsets[mid + 1] <= y) low = mid + 1;
    else high = mid;
  }
  return low;
}

/** The first index whose item starts at or below `y`. */
function firstStartingAfter(offsets: Float64Array, y: number): number {
  let low = 0;
  let high = offsets.length - 1;
  while (low < high) {
    const mid = (low + high) >> 1;
    if (offsets[mid] < y) low = mid + 1;
    else high = mid;
  }
  return low;
}
