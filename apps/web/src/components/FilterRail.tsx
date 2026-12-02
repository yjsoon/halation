import { useRef, useState, type ReactNode } from "react";
import type { Interval } from "../api/types";
import { splitCategoryGroups, UNCATEGORISED_CATEGORY_ID } from "../lib/categories";
import {
  calendarMonthOf,
  formatDateRange,
  formatMonthName,
  matchPreset,
  RANGE_PRESETS,
  REPORT_RANGE_PRESETS,
  shiftMonth,
  todayIso,
} from "../lib/dates";
import { usePlan } from "../state/plan";
import type { Filters } from "../state/filters";
import { MultiSelect, type MultiSelectOption } from "./MultiSelect";

interface Props {
  filters: Filters;
  setFilters: (patch: Partial<Filters>) => void;
  intervals?: Interval[];
  showCategories?: boolean;
  groups?: Array<"flag" | "payee" | "category" | "memo">;
  busy?: boolean;
  collapsible?: boolean;
  /** An account register: its account is the page, not a filter, so Clear filters keeps it. */
  accountScopeFixed?: boolean;
  throughToday?: boolean;
  /** Rows the page leaves out for a reason no control here shows (a report drill-down). */
  scopeNote?: string;
  /** More of the page's own controls on the collapsed bar's line, after the summary. */
  children?: ReactNode;
}

export function FilterRail({ filters, setFilters, intervals, showCategories = true, groups, busy = false, collapsible = false, accountScopeFixed = false, throughToday = false, scopeNote, children }: Props) {
  const [open, setOpen] = useState(false);
  const stackRef = useRef<HTMLDivElement>(null);
  const { accounts, categoryGroups } = usePlan();
  const presets = throughToday ? REPORT_RANGE_PRESETS : RANGE_PRESETS;
  const activePreset = matchPreset(filters.from, filters.to, presets);
  const month = calendarMonthOf(filters.from, filters.to);

  const accountOptions: MultiSelectOption[] = [
    ...accounts
      .filter((account) => !account.closed)
      .map((account) => ({ id: account.id, label: account.name, group: "Open accounts" })),
    ...accounts
      .filter((account) => account.closed)
      .map((account) => ({ id: account.id, label: account.name, group: "Closed accounts" })),
  ];

  const { primary, quiet } = splitCategoryGroups(categoryGroups);
  const categoryOptions: MultiSelectOption[] = [
    ...primary.flatMap((group) =>
      group.categories.map((category) => ({ id: category.id, label: category.name, group: group.name })),
    ),
    { id: UNCATEGORISED_CATEGORY_ID, label: "Uncategorised", group: "Needs a category", muted: true },
    ...quiet.flatMap((group) =>
      group.categories.map((category) => ({
        id: category.id,
        label: category.name,
        group: group.name,
        muted: true,
      })),
    ),
  ];

  const selectedInterval = intervals?.includes(filters.interval) ? filters.interval : intervals?.[0];
  const hasActiveFilters = Boolean(
    filters.from ||
      (filters.to && !(throughToday && !filters.from && filters.to === todayIso())) ||
      (!accountScopeFixed && filters.accountIds.length) ||
      (showCategories && filters.categoryIds.length) ||
      (selectedInterval && selectedInterval !== "month") ||
      (groups && filters.groupBy !== "flag"),
  );

  const summary = [
    formatDateRange(filters.from, filters.to),
    // An account register's one account is its title, not news.
    accountScopeFixed
      ? null
      : filters.accountIds.length
        ? `${filters.accountIds.length} account${filters.accountIds.length === 1 ? "" : "s"}`
        : "All accounts",
    showCategories
      ? filters.categoryIds.length
        ? `${filters.categoryIds.length} categor${filters.categoryIds.length === 1 ? "y" : "ies"}`
        : "All categories"
      : null,
    selectedInterval ? `${selectedInterval} intervals` : null,
    groups ? `By ${filters.groupBy}` : null,
    scopeNote,
  ]
    .filter(Boolean)
    .join(" · ");

  const clearFilters = () => {
    // "Clear filters" goes once nothing is set; keep keyboard focus in the
    // rail (on All, or the Filters toggle when collapsed) rather than <body>.
    const stack = stackRef.current;
    const all = [...(stack?.querySelectorAll<HTMLButtonElement>(".segmented[aria-label='Date range'] button") ?? [])].at(-1);
    (all ?? stack?.querySelector<HTMLButtonElement>(".filter-toggle"))?.focus();
    setFilters({
      from: undefined,
      to: throughToday ? todayIso() : undefined,
      ...(accountScopeFixed ? {} : { accountIds: [] }),
      categoryIds: [],
      // Only a page with an interval control has an interval to reset.
      ...(intervals?.length ? { interval: intervals.includes("month") ? "month" : intervals[0] } : {}),
      groupBy: "flag",
    });
  };

  return (
    <div className="filter-stack" ref={stackRef}>
      {collapsible && (
        <div className="filter-bar">
          <button
            type="button"
            className="filter-toggle"
            aria-expanded={open}
            onClick={() => setOpen((current) => !current)}
          >
            {open ? "Filters ▴" : "Filters ▾"}
          </button>
          <span className="filter-summary-text">{summary}</span>
          {hasActiveFilters && (
            <button type="button" className="text-button" onClick={clearFilters}>
              Clear filters
            </button>
          )}
          {children}
        </div>
      )}
      {(!collapsible || open) && (
      <div className={busy ? "filter-rail filter-rail-busy" : "filter-rail"}>
        {month && (
          <div className="filter-cluster">
            <span className="rail-label">Month</span>
            <div className="month-stepper" role="group" aria-label="Month">
              <button
                type="button"
                className="month-step"
                onClick={() => setFilters(shiftMonth(month, -1, throughToday))}
                aria-label="Previous month"
              >
                ‹
              </button>
              <span className="month-label">{formatMonthName(month)}</span>
              <button
                type="button"
                className="month-step"
                onClick={() => setFilters(shiftMonth(month, 1, throughToday))}
                aria-label="Next month"
                disabled={throughToday && month >= todayIso().slice(0, 7)}
              >
                ›
              </button>
            </div>
          </div>
        )}

        <div className="filter-cluster">
          <span className="rail-label">Range</span>
          <div className="segmented" role="group" aria-label="Date range">
            {presets.map((preset) => (
              <button
                key={preset.id}
                type="button"
                aria-pressed={preset.id === activePreset}
                className={preset.id === activePreset ? "segment segment-active" : "segment"}
                onClick={() => setFilters(preset.range())}
              >
                {preset.label}
              </button>
            ))}
          </div>
        </div>

        <div className="filter-cluster">
          <span className="rail-label">Dates</span>
          <div className="custom-range">
            <input
              type="date"
              value={filters.from ?? ""}
              onChange={(event) => setFilters({
                from: event.target.value || undefined,
                to: throughToday && filters.to && event.target.value > filters.to ? undefined : filters.to,
              })}
              aria-label="From date"
            />
            <span className="range-dash">-</span>
            <input
              type="date"
              value={filters.to ?? ""}
              onChange={(event) => setFilters({ from: filters.from, to: event.target.value || undefined })}
              aria-label="To date"
            />
          </div>
        </div>

        <div className="filter-cluster">
          <span className="rail-label">Scope</span>
          <div className="filter-actions">
            <MultiSelect
              label="Accounts"
              options={accountOptions}
              selected={filters.accountIds}
              onChange={(accountIds) => setFilters({ accountIds })}
            />

            {showCategories && (
              <MultiSelect
                label="Categories"
                options={categoryOptions}
                selected={filters.categoryIds}
                onChange={(categoryIds) => setFilters({ categoryIds })}
              />
            )}
          </div>
        </div>

        {intervals && (
          <div className="filter-cluster">
            <span className="rail-label">Interval</span>
            <div className="segmented" role="group" aria-label="Interval">
              {intervals.map((interval) => (
                <button
                  key={interval}
                  type="button"
                  aria-pressed={interval === filters.interval}
                  className={interval === filters.interval ? "segment segment-active" : "segment"}
                  onClick={() => setFilters({ interval })}
                >
                  {interval[0].toUpperCase() + interval.slice(1)}
                </button>
              ))}
            </div>
          </div>
        )}

        {groups && (
          <div className="filter-cluster">
            <span className="rail-label">Group</span>
            <div className="segmented" role="group" aria-label="Group rewards">
              {groups.map((group) => (
                <button
                  key={group}
                  type="button"
                  aria-pressed={group === filters.groupBy}
                  className={group === filters.groupBy ? "segment segment-active" : "segment"}
                  onClick={() => setFilters({ groupBy: group })}
                >
                  {group[0].toUpperCase() + group.slice(1)}
                </button>
              ))}
            </div>
          </div>
        )}
      </div>
      )}

      {!collapsible && (
        <div className="filter-summary">
          <span className="filter-summary-text">{summary}</span>
          <div className="filter-actions">
            {hasActiveFilters && (
              <button type="button" className="text-button" onClick={clearFilters}>
                Clear filters
              </button>
            )}
          </div>
        </div>
      )}
    </div>
  );
}
