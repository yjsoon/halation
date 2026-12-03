import { memo, useCallback, useDeferredValue, useEffect, useLayoutEffect, useMemo, useRef, useState, type RefObject } from "react";
import { Link, useLocation, useNavigate, useOutletContext, useSearchParams } from "react-router-dom";
import { ApiError, api, BulkApprovalError, useApi } from "../api/client";
import type {
  AccountReconciliationPreview,
  AccountReconciliationResult,
  CreditCard,
  Payee,
  ReconciliationMismatchDetail,
  RewardsReport,
  ScheduledTransaction,
  ScheduledTransactionInput,
  Subtransaction,
  Transaction,
} from "../api/types";
import { colourNamesByAccount, ledgerFlagNames, namedFlagLabel } from "../lib/reward-flag-names";
import { FilterRail } from "../components/FilterRail";
import { FlagTag } from "../components/FlagTag";
import { FLAG_COLOURS, flagTitle } from "../lib/flags";
import { CategorySelect } from "../components/CategorySelect";
import { CardTermsDialog } from "../components/CardTermsDialog";
import { AccountSettings } from "../components/AccountSettings";
import { CategorySuggestionReview } from "../components/CategorySuggestionReview";
import { RegisterComposeRow } from "../components/RegisterComposeRow";
import { expectedMastheads, mastheadScene, RegisterMasthead, rememberMastheads } from "../components/RegisterMasthead";
import { RegisterEditableRow, type RowEditSurface } from "../components/RegisterEditableRow";
import { isCardAccount } from "../lib/card-payments";
import { splitCategoryGroups, UNCATEGORISED_CATEGORY_ID } from "../lib/categories";
import { appliedReviewItems, reviewRows, suggestionRequestItems, suggestionTargets, type SuggestionReviewRow } from "../lib/category-suggestions";
import { formatDate, todayIso, trailingMonthsRange } from "../lib/dates";
import { stableHash } from "../lib/hash";
import { amountPlaceholder, currentCurrencyFormat, formatMoney, parseMilliunits, splitTypedSign } from "../lib/money";
import {
  approveAllLabel,
  approvedToast,
  beginApproval,
  eligibleApprovalIds,
  emptyApprovalSession,
  failApproval,
  finishApproval,
  interruptedToast,
  planApproval,
  rowLooksApproved,
} from "../lib/register-approval";
import { useUnapprovedCount } from "../state/use-unapproved-count";
import { fetchTransactionQueue, fetchUnapprovedQueue } from "../lib/unapproved-queue";
import { ClaimGlyph } from "../components/FollowUpChips";
import { resolvedSinceCount, showsUnapprovedBadge, unapprovedBadgeCount, unapprovedBadgeLabel } from "../lib/unapproved-badge";
import {
  closedCompose,
  addEntryHref,
  composePayload,
  reduceCompose,
  type RegisterComposeState,
  duplicateComposeDraft,
  quickEntryCopy,
} from "../lib/register-compose";
import { useIsPhone } from "../lib/use-is-phone";
import {
  focusForRowError,
  idleRowEdit,
  changesReconciliationGraph,
  linkedTransferIds,
  planRowCommit,
  reduceRowEdit,
  registerRowDomId,
  rowId,
  sessionRowGone,
  type RegisterRowEditAction,
  type RegisterRowEditSession,
} from "../lib/register-row-edit";
import type { ShellOutletContext } from "../lib/use-as-of-today-balances";
import { dateInRegisterWindow, isUpcomingRegisterDate, registerFetchUntilDate } from "../lib/register-current";
import { bloomRows, postedRowDomId } from "../lib/halation-bloom";
import { fillRegisterHorizon, REGISTER_PAGE_SIZE } from "../lib/register-horizon";
import { useRegisterWindow } from "../lib/register-window";
import {
  fieldsFromSchedule,
  matchesRegisterQuery,
  mergeSearchRows,
  moneyFormatFromPlan,
  parseRegisterQuery,
  searchStatusCopy,
  transactionMatchesQuery,
} from "../lib/register-search";
import { applyClearedOverlays, applyRegisterPatches, deletedIdsForRemoval, reconcileClearedOverlays, retainInFlightPatches, supersedeClearedOverlays, unlinkSplitMirrorParent } from "../lib/register-rows";
import { applyDeepLinkedTransactionMutation, deepLinkedTransactionForRegister, deepLinkTargetsRow, mergeDeepLinkedTransaction, parseTransactionDeepLink, type DeepLinkedTransactionResolution } from "../lib/transaction-deep-link";
import { bulkDeleteFollowUp, bulkOutcomeIsComplete, bulkOutcomeToast, bulkWriteTouchesReconciliation, categorisableRows, clearedTargets, remainingWorkIds, type BulkWriteKind } from "../lib/register-bulk";
import {
  emptySelection,
  headerState,
  reduceSelection,
  selectedIds,
  type RegisterSelectionIntent,
} from "../lib/register-selection";
import { activeSchedulesForScope, repeatScheduleInput, scheduleRecurrence, unresolvedRepeatPayees } from "../lib/schedules";
import { useFilters } from "../state/filters";
import { useConfirmationFocus } from "../lib/use-confirmation-focus";
import { usePlan } from "../state/plan";
import { isCachedPayees, isCachedRegisterPage, isCachedScheduled } from "../state/cache-shapes";
import type { CachedRegisterPage } from "../state/cache-shapes";
import { currentCacheEpoch, readSlot, shouldUseCache, writeSlot } from "../state/reference-cache";
import { useCachedApi } from "../state/use-cached-api";
import { StatusPanel } from "../components/StatusPanel";
import { ClearedStatus } from "../components/ClearedStatus";
import { confirmedMessage } from "../lib/follow-up";
import { RegisterScheduledDisclosure } from "../components/RegisterScheduledDisclosure";

/** The bulk Flag menu's "Remove flag" option; "" is its placeholder. */
const NO_FLAG = "none";
const IDLE_ROW_EDIT: RegisterRowEditSession = { status: "idle" };
const NO_PAYEES: readonly Payee[] = [];
const NO_FLAG_NAMES: Record<string, string> = {};

// Older loads in a row that may list nothing in this view before the
// register stops loading on its own and offers to search further back.
const OLDER_LOADS_PER_WALK = 10;

function hasUncategorisedLine(txn: Transaction): boolean {
  if (txn.subtransactions?.length) {
    return txn.subtransactions.some((sub) => sub.category_id === null && !sub.transfer_account_id);
  }
  return txn.category_id === null && !txn.transfer_account_id;
}

type ReconcileDraft = {
  accountId: string;
  statementDate: string;
  statementBalance: string;
  // The balance is typed without a sign: a phone's decimal keypad has no minus key.
  statementBelowZero: boolean;
  operationSeed: string;
  reviewReady: boolean;
  confirmationChecked: boolean;
  mismatch: ReconciliationMismatchDetail | null;
};

function statementBalanceOf(draft: ReconcileDraft): number | null {
  const entered = parseMilliunits(draft.statementBalance);
  if (entered === null || entered === 0) return entered;
  return draft.statementBelowZero ? -Math.abs(entered) : entered;
}

type ReportLine = Pick<Subtransaction, "amount" | "category_id" | "transfer_account_id" | "transfer_transaction_id">;

/**
 * The reports' own rule for a line (a whole transaction, or one split line):
 * it counts unless it is an uncategorised transfer leg, so a categorised
 * transfer to a tracking account (a loan payment) stays in.
 */
function countsInReports(line: ReportLine): boolean {
  return line.category_id !== null || (!line.transfer_account_id && !line.transfer_transaction_id);
}

function reportLines(txn: Transaction): readonly ReportLine[] {
  return txn.subtransactions?.length ? txn.subtransactions : [txn];
}


export function TransactionsPage() {
  const { filters, setFilters } = useFilters({ defaultRange: () => trailingMonthsRange(2) });
  const { accounts, categoryGroups, planId, planSelectionError, userId, ledgerKnowledge, validatedKnowledge, cacheEpoch, reload, categoriserEnabled } = usePlan();
  const cacheIdentity = useMemo(() => ({ userId, planId }), [userId, planId]);
  const payees = useCachedApi<Payee[]>({
    slot: "payees",
    key: planId,
    identity: cacheIdentity,
    serverKnowledge: validatedKnowledge,
    guard: isCachedPayees,
    fetcher: () => api.payees(planId),
    cacheEpoch,
  });
  const rewardsSnapshot = useApi(`${planId}:reward-flag-names`, () => api.rewardsTrackerSnapshot(planId));
  const [savedRewardCards, setSavedRewardCards] = useState<{ planId: string; cards: Record<string, CreditCard> }>({ planId, cards: {} });
  const rewardCards = useMemo(() => rewardsSnapshot.data?.cards.map((card) =>
    savedRewardCards.planId === planId ? savedRewardCards.cards[card.id] ?? card : card),
  [planId, rewardsSnapshot.data, savedRewardCards]);
  const colourNamesByAccountId = useMemo(
    () => colourNamesByAccount(rewardCards),
    [rewardCards],
  );
  const [params] = useSearchParams();
  const deepLinkParameterKey = JSON.stringify([
    params.getAll("plan"),
    params.getAll("transaction"),
    params.getAll("subtransaction"),
  ]);
  const deepLink = useMemo(() => {
    const deepLinkParams = new URLSearchParams();
    for (const name of ["plan", "transaction", "subtransaction"] as const) {
      for (const value of params.getAll(name)) deepLinkParams.append(name, value);
    }
    return parseTransactionDeepLink(deepLinkParams);
  }, [deepLinkParameterKey]);
  const [deepLinkedTransaction, setDeepLinkedTransaction] = useState<DeepLinkedTransactionResolution>(
    { key: "", transaction: null, loading: false, error: null },
  );
  const [search, setSearch] = useState("");
  const navigate = useNavigate();
  const isPhone = useIsPhone();
  const deferredSearch = useDeferredValue(search);
  const flow = params.get("flow");
  const selectedAccount = filters.accountIds.length === 1
    ? accounts.find((account) => account.id === filters.accountIds[0])
    : undefined;
  const selectedRewardCard = selectedAccount && isCardAccount(selectedAccount)
    ? rewardCards?.find((card) => card.ynabAccountId === selectedAccount.id)
    : undefined;
  const visibleAccounts = useMemo(
    () => filters.accountIds.length
      ? accounts.filter((account) => filters.accountIds.includes(account.id))
      : accounts,
    [accounts, filters.accountIds],
  );
  const registerAccountIds = useMemo(() => new Set(visibleAccounts.map((account) => account.id)), [visibleAccounts]);
  const balanceAccounts = useMemo(
    () => filters.accountIds.length ? visibleAccounts : visibleAccounts.filter((account) => !account.closed),
    [filters.accountIds.length, visibleAccounts],
  );
  const registerLabel = filters.accountIds.length === 0
    ? "Ledger"
    : selectedAccount?.name
      ?? (filters.accountIds.length === 1 ? "Account unavailable" : "Selected accounts");
  // The shell's as-of-today figures, so the header leads with what the sidebar shows.
  const todayBalances = useOutletContext<ShellOutletContext | undefined>()?.todayBalances;
  const balances = balanceAccounts.reduce(
    (summary, account) => ({
      cleared: summary.cleared + account.cleared_balance,
      uncleared: summary.uncleared + account.uncleared_balance,
      working: summary.working + account.balance,
      today: summary.today + (todayBalances?.get(account.id) ?? account.balance),
    }),
    { cleared: 0, uncleared: 0, working: 0, today: 0 },
  );

  const listKey = JSON.stringify({
    planId,
    from: filters.from,
    to: filters.to,
    accountIds: filters.accountIds,
    categoryIds: filters.categoryIds,
    flow,
  });
  const [refreshGeneration, setRefreshGeneration] = useState(0);
  // The card's progress for the sunrise masthead. Refetched when the ledger moves, keeping the last
  // report on screen meanwhile so the header does not drop back to the plain one between fetches.
  // Asked for before the reward cards arrive, as the report alone decides the masthead.
  const selectedCardAccount = selectedAccount && isCardAccount(selectedAccount) ? selectedAccount : undefined;
  const mastheadAccountId = selectedCardAccount && (selectedRewardCard || (!rewardsSnapshot.data && !rewardsSnapshot.error))
    ? selectedCardAccount.id
    : undefined;
  const mastheadReport = useApi(
    mastheadAccountId ? JSON.stringify([planId, mastheadAccountId, refreshGeneration, validatedKnowledge, cacheEpoch]) : "register-masthead-idle",
    () => mastheadAccountId ? api.rewards({ plan_id: planId, account_ids: mastheadAccountId }) : Promise.resolve(null),
  );
  const lastMastheadReport = useRef<{ accountId: string; report: RewardsReport } | null>(null);
  if (mastheadAccountId && mastheadReport.data) lastMastheadReport.current = { accountId: mastheadAccountId, report: mastheadReport.data };
  const masthead = mastheadScene(
    mastheadReport.error || lastMastheadReport.current?.accountId !== mastheadAccountId ? null : lastMastheadReport.current?.report,
    mastheadAccountId,
  );
  // Until the report answers, a card account expected to get the masthead holds its shape rather than
  // showing the plain header first. Before the cards load, what they said last time decides.
  const mastheadPending = !masthead && mastheadAccountId !== undefined && !mastheadReport.error
    && lastMastheadReport.current?.accountId !== mastheadAccountId
    && (rewardCards
      ? rewardCards.filter((card) => card.ynabAccountId === mastheadAccountId).length === 1
      : expectedMastheads(planId)?.includes(mastheadAccountId) ?? true);
  useEffect(() => {
    if (rewardCards) rememberMastheads(planId, rewardCards);
  }, [planId, rewardCards]);
  const requestVersionRef = useRef(0);
  /** The list key whose rows the register last started filling, so a refresh can tell itself from a new list. */
  const shownListKeyRef = useRef<string | null>(null);
  const today = todayIso();
  const fetchUntilDate = registerFetchUntilDate(filters.to, today);
  const pageQuery = useMemo(
    () => ({ since_date: filters.from, until_date: fetchUntilDate, limit: REGISTER_PAGE_SIZE }),
    [fetchUntilDate, filters.from],
  );
  const [page, setPage] = useState({
    transactions: [] as Transaction[],
    hasMore: false,
    nextOffset: null as number | null,
    loading: true,
    filling: true,
    loadingMore: false,
    loaded: false,
    error: null as string | null,
  });
  const [searchPage, setSearchPage] = useState({
    query: "",
    transactions: [] as Transaction[],
    hasMore: false,
    nextOffset: null as number | null,
    loading: false,
    loadingMore: false,
    error: null as string | null,
  });
  // Parsed with the plan's currency format, exactly as the server parses `q`,
  // so local, scheduled and server matches agree on "£12.50" or "12,50".
  const currencyFormat = currentCurrencyFormat();
  const registerQuery = useMemo(
    () => parseRegisterQuery(deferredSearch, moneyFormatFromPlan(currencyFormat)),
    [currencyFormat, deferredSearch],
  );
  const searchVersionRef = useRef(0);
  // The current walk back through older pages: the view and row count it
  // started from, and how many loads it has made without listing a row.
  // Multi-account and category views filter plan-wide pages locally, so a
  // page can add nothing they list; after OLDER_LOADS_PER_WALK such loads the
  // footer stops loading on its own and offers to search further back.
  const [olderTap, setOlderTap] = useState<{ viewKey: string; rowCount: number; loads: number } | null>(null);
  const [footerInView, setFooterInView] = useState(false);
  const footerObserverRef = useRef<IntersectionObserver | null>(null);
  const footerRef = useCallback((footer: HTMLDivElement | null) => {
    footerObserverRef.current?.disconnect();
    footerObserverRef.current = null;
    if (!footer || typeof IntersectionObserver === "undefined") {
      setFooterInView(false);
      return;
    }
    const observer = new IntersectionObserver(
      ([entry]) => setFooterInView(Boolean(entry?.isIntersecting)),
      { rootMargin: "0px 0px 400px 0px" },
    );
    observer.observe(footer);
    footerObserverRef.current = observer;
  }, []);
  const [pendingDeletion, setPendingDeletion] = useState<Transaction | null>(null);
  const [pendingBulkDeletion, setPendingBulkDeletion] = useState<readonly Transaction[] | null>(null);
  // A save that would change what a reconciliation counted waits here for
  // the reader's answer, as on iOS; focus goes back to the field it left.
  const [pendingReconciledSave, setPendingReconciledSave] = useState<{ approve: boolean } | null>(null);
  const reconciledSaveCancelRef = useRef<HTMLButtonElement>(null);
  const reconciledSaveReturnRef = useRef<HTMLElement | null>(null);
  const cancelReconciledSave = () => {
    setPendingReconciledSave(null);
    const field = reconciledSaveReturnRef.current;
    reconciledSaveReturnRef.current = null;
    if (field?.isConnected) field.focus();
  };
  useEffect(() => {
    if (pendingReconciledSave) reconciledSaveCancelRef.current?.focus();
  }, [pendingReconciledSave]);
  // The confirmation renders above the register, behind the row that asked
  // for it in tab order, so a keyboard user is taken to its Cancel button.
  const deleteCancelRef = useRef<HTMLButtonElement>(null);
  const bulkDeleteCancelRef = useRef<HTMLButtonElement>(null);
  const deletionRowDomId = useRef<string | null>(null);
  useEffect(() => {
    if (pendingDeletion) {
      deletionRowDomId.current = registerRowDomId({ kind: "posted", transaction: pendingDeletion });
      deleteCancelRef.current?.focus();
      return;
    }
    // Cancelled (or deleted): back to the row when it is still there.
    const rowElement = deletionRowDomId.current ? document.getElementById(deletionRowDomId.current) : null;
    deletionRowDomId.current = null;
    if (rowElement && (document.activeElement === null || document.activeElement === document.body)) {
      rowElement.focus({ preventScroll: true });
    }
  }, [pendingDeletion?.id]);
  // The bulk bar's own button opened the bulk confirmation, the review and
  // the reconcile editor; when that control is gone (the selection was
  // cleared by the write), focus stays in the register at select-all.
  const selectAllFallback = () => {
    // Phones hide select-all and Add (the masthead adds there), so focus
    // goes to the always-present Filters toggle instead.
    const shown = (element: HTMLElement | null) => (element?.offsetWidth ? element : null);
    return shown(document.querySelector<HTMLInputElement>("input[aria-label='Select all visible transactions']"))
      ?? shown(addTransactionRef.current)
      ?? document.querySelector<HTMLButtonElement>(".filter-toggle");
  };
  useConfirmationFocus(pendingBulkDeletion, bulkDeleteCancelRef, selectAllFallback);
  const [suggestionReview, setSuggestionReview] = useState<SuggestionReviewRow[] | null>(null);
  const [suggesting, setSuggesting] = useState(false);
  // "Suggest categories" is disabled while Jev answers, which drops focus, so
  // the review restores to that button rather than to whatever had focus.
  const suggestButtonRef = useRef<HTMLButtonElement>(null);
  const suggestionHeadingRef = useRef<HTMLHeadingElement>(null);
  useConfirmationFocus(suggestionReview !== null, suggestionHeadingRef, () =>
    suggestButtonRef.current?.isConnected ? suggestButtonRef.current : selectAllFallback());
  const [reconcileDraft, setReconcileDraft] = useState<ReconcileDraft | null>(null);
  const [cardTermsOpen, setCardTermsOpen] = useState(false);
  const [cardTermsGeneration, setCardTermsGeneration] = useState(0);
  const [cardSettingsAccountId, setCardSettingsAccountId] = useState<string | null>(null);
  const [cardSettingsSaving, setCardSettingsSaving] = useState(false);
  const cardSettingsButtonRef = useRef<HTMLButtonElement>(null);
  const cardSettingsFirstFieldRef = useRef<HTMLInputElement>(null);
  const cardSettingsOpen = Boolean(selectedAccount && cardSettingsAccountId === selectedAccount.id);
  useConfirmationFocus(cardSettingsOpen, cardSettingsFirstFieldRef, () => cardSettingsButtonRef.current);
  const reconcileFirstFieldRef = useRef<HTMLSelectElement>(null);
  // Review swaps its button for a Confirm that starts disabled, so focus
  // moves to the review it opened rather than falling to the page.
  const reconcileReviewRef = useRef<HTMLDivElement>(null);
  const reconcileReviewReady = Boolean(reconcileDraft?.reviewReady);
  useEffect(() => {
    if (reconcileReviewReady) reconcileReviewRef.current?.focus();
  }, [reconcileReviewReady]);
  // Phones hide Add, so the editor's Escape lands where the bulk bar's does.
  useConfirmationFocus(reconcileDraft?.operationSeed, reconcileFirstFieldRef, () =>
    (addTransactionRef.current?.offsetWidth ? addTransactionRef.current : selectAllFallback()));
  const [reconciliationPreviewGeneration, setReconciliationPreviewGeneration] = useState(0);
  const [mutationError, setMutationError] = useState<string | null>(null);
  const [mutationSuccess, setMutationSuccess] = useState<string | null>(null);
  // Rows to bloom once they are back on screen as idle rows (lib/halation-bloom.ts).
  // A committed edit refetches the first page, which empties the table for a
  // moment, so the bloom waits for the rows to land rather than firing at nothing.
  const [bloomIds, setBloomIds] = useState<string[]>([]);
  // The row a keyboard save came from. The refetch remounts it, dropping focus
  // to <body>, so focus goes back to it when it lands, as Esc already does.
  const refocusRowIdRef = useRef<string | null>(null);
  // A page that sends the reader here, such as New account after Create
  // account, asks for the heading so focus does not fall to the page.
  const location = useLocation();
  const headingRef = useRef<HTMLHeadingElement>(null);
  // The reward masthead replaces the plain header once it loads, which mounts
  // a new heading; one that had focus hands it to its replacement.
  const headingHadFocusRef = useRef(false);
  const setHeading = useCallback((element: HTMLHeadingElement | null) => {
    if (element) {
      headingRef.current = element;
      if (headingHadFocusRef.current) {
        headingHadFocusRef.current = false;
        element.focus({ preventScroll: true });
      }
      return;
    }
    headingHadFocusRef.current = headingRef.current !== null && document.activeElement === headingRef.current;
    headingRef.current = null;
  }, []);
  useEffect(() => {
    if ((location.state as { focusHeading?: boolean } | null)?.focusHeading) {
      headingRef.current?.focus({ preventScroll: true });
    }
  }, [location.key]);
  useEffect(() => {
    if (!bloomIds.length) return;
    const onScreen = bloomIds.some((id) => document.getElementById(id));
    if (!onScreen && (page.loading || page.filling)) return;
    bloomRows(bloomIds);
    setBloomIds([]);
    // A row saved to a date after today moves under Scheduled, out of sight;
    // focus then stays in the register rather than dropping to <body>.
    const refocus = refocusRowIdRef.current
      ? document.getElementById(refocusRowIdRef.current) ?? selectAllFallback()
      : null;
    refocusRowIdRef.current = null;
    if (refocus && (document.activeElement === null || document.activeElement === document.body)) {
      refocus.focus({ preventScroll: true });
    }
  }, [bloomIds, page.filling, page.loading, page.transactions]);
  const [mutatingId, setMutatingId] = useState<string | null>(null);
  const [unapprovedOnly, setUnapprovedOnlyState] = useState(false);
  // Follow-up lists: "to confirm" (rows whose amount is an estimate) and "to
  // claim". Like the approval queue they ignore the date window, and only one
  // of the three lists shows at a time.
  const [followUpOnly, setFollowUpOnlyState] = useState<FollowUpList | null>(null);
  // Local filters change what is listed without reloading; a ledger reload
  // clears the tap outright.
  const olderTapViewKey = `${listKey}|${unapprovedOnly}|${followUpOnly ?? ""}`;
  const toConfirmOnly = followUpOnly === "needs_confirmation";
  const toClaimOnly = followUpOnly === "to_claim";
  const setUnapprovedOnly = (update: boolean | ((current: boolean) => boolean)) => {
    setUnapprovedOnlyState((current) => {
      const next = typeof update === "function" ? update(current) : update;
      if (next) setFollowUpOnlyState(null);
      return next;
    });
  };
  const toggleFollowUpOnly = (list: FollowUpList) => {
    setFollowUpOnlyState((current) => {
      const next = current === list ? null : list;
      if (next) setUnapprovedOnlyState(false);
      return next;
    });
  };
  /** Any queue: the date window, search paging and schedules step aside. */
  const queueMode = unapprovedOnly || followUpOnly !== null;
  const [selection, setSelection] = useState(() => emptySelection(listKey));
  const [replacements, setReplacements] = useState<ReadonlyMap<string, Transaction>>(() => new Map());
  const [clearedOverlays, setClearedOverlays] = useState<ReadonlyMap<string, Transaction["cleared"]>>(() => new Map());
  const [rowEdit, setRowEdit] = useState<RegisterRowEditSession>(idleRowEdit);
  const rowEditRef = useRef(rowEdit);
  const replaceRowEdit = (next: RegisterRowEditSession) => {
    rowEditRef.current = next;
    setRowEdit(next);
  };
  const [deletedIds, setDeletedIds] = useState<ReadonlySet<string>>(() => new Set());
  const [approvalSession, setApprovalSession] = useState(emptyApprovalSession);
  const approvalSessionRef = useRef(approvalSession);
  const [compose, setCompose] = useState<RegisterComposeState>(closedCompose);
  // Closing the compose row (Esc, Cancel or a save) unmounts the focused
  // field; hand focus back to "+ Add transaction" rather than to <body>.
  const addTransactionRef = useRef<HTMLButtonElement>(null);
  const composeWasOpen = useRef(false);
  useEffect(() => {
    const closed = composeWasOpen.current && compose.status !== "open";
    composeWasOpen.current = compose.status === "open";
    if (closed && (document.activeElement === null || document.activeElement === document.body)) {
      addTransactionRef.current?.focus({ preventScroll: true });
    }
  }, [compose.status]);
  const [composeFocus, setComposeFocus] = useState(0);
  const mutationLockRef = useRef(false);
  const clearedInFlightRef = useRef(new Set<string>());
  const [writeLocked, setWriteLocked] = useState(false);
  const selectedAccountId = filters.accountIds.length === 1 ? filters.accountIds[0]! : null;

  useEffect(() => {
    if (deepLink.kind !== "valid" || deepLink.link.planId !== planId) {
      setDeepLinkedTransaction({ key: "", transaction: null, loading: false, error: null });
      return;
    }
    const { transactionId, subtransactionId } = deepLink.link;
    const key = `${planId}:${transactionId}:${subtransactionId ?? ""}`;
    let cancelled = false;
    setDeepLinkedTransaction({ key, transaction: null, loading: true, error: null });
    api.transaction(planId, transactionId)
      .then((transaction) => {
        if (cancelled) return;
        if (!deepLinkTargetsRow(deepLink.link, transaction)) {
          setDeepLinkedTransaction({
            key,
            transaction: null,
            loading: false,
            error: subtransactionId
              ? "The linked split line was not found in this transaction."
              : "The linked transaction did not match the requested ID.",
          });
          return;
        }
        setDeepLinkedTransaction({ key, transaction, loading: false, error: null });
      })
      .catch((cause) => {
        if (cancelled) return;
        const notFound = cause instanceof ApiError && cause.status === 404;
        setDeepLinkedTransaction({
          key,
          transaction: null,
          loading: false,
          error: notFound ? "The linked transaction was not found in this plan." : `Could not open the linked transaction: ${cause instanceof Error ? cause.message : String(cause)}`,
        });
      });
    return () => { cancelled = true; };
  }, [deepLink, planId, refreshGeneration]);

  const composeScope = selectedAccountId ?? (filters.accountIds.join(",") || "all");
  const toastFollowsScopeRef = useRef(false);
  // Opening another account closes what was open on the last one: a draft
  // or confirmation there must not act on rows that are no longer on screen.
  useEffect(() => {
    setCompose(closedCompose());
    setPendingDeletion(null);
    setPendingBulkDeletion(null);
    setPendingReconciledSave(null);
    setReconcileDraft(null);
    setSearch("");
    setUnapprovedOnlyState(false);
    setFollowUpOnlyState(null);
    // A toast belongs to the account it was about, except the one that
    // reports the deletion that brought the reader to the Ledger.
    if (toastFollowsScopeRef.current) toastFollowsScopeRef.current = false;
    else setMutationSuccess(null);
  }, [composeScope]);
  // Bumped after a row's Repeat adds a schedule: settled rows survive a local
  // write, so the Scheduled disclosure refetches only when its key moves.
  const [scheduleGeneration, setScheduleGeneration] = useState(0);
  const schedules = useCachedApi<ScheduledTransaction[]>({
    slot: "scheduled",
    key: `${planId}:scheduled-transactions:${scheduleGeneration}`,
    identity: cacheIdentity,
    serverKnowledge: validatedKnowledge,
    guard: isCachedScheduled,
    fetcher: () => api.scheduledTransactions(planId),
    cacheEpoch,
  });
  // The count endpoint is scoped to the plan or to one account, so it can only
  // stand in for the queue when the register is scoped the same way. A register
  // filtered to several accounts, to categories or to a report's rows has no
  // matching count, and keeps counting rows.
  const countMatchesRegisterScope = filters.accountIds.length <= 1 && !filters.categoryIds.length && !flow;
  // The badge, eagerly: one bounded count, so the register never waits on the
  // queue behind it.
  const unapprovedCountQuery = useUnapprovedCount({
    planId,
    accountId: selectedAccountId,
    from: filters.from,
    to: filters.to,
    until: fetchUntilDate,
    enabled: countMatchesRegisterScope,
    refreshGeneration,
    ledgerVersion: { validatedKnowledge, cacheEpoch },
  });
  // Loaded only when the approval flow is open, or when the count cannot stand
  // in for it. `null` is "not loaded"; `[]` is "loaded, and empty".
  const approvalQueueNeeded = unapprovedOnly || !countMatchesRegisterScope;
  const approvalQueue = useApi<Transaction[] | null>(
    JSON.stringify({ planId, selectedAccountId, from: filters.from, to: filters.to, refreshGeneration, approvalQueueNeeded }),
    () => approvalQueueNeeded
      ? fetchUnapprovedQueue(planId, selectedAccountId, { since_date: filters.from, until_date: fetchUntilDate })
      : Promise.resolve(null),
  );
  // Always loaded: the lists are short, and their lengths are the "to confirm"
  // and "to claim" pills.
  const followUpKey = { planId, selectedAccountId, refreshGeneration, validatedKnowledge, cacheEpoch };
  const confirmationQueue = useFollowUpQueue(followUpKey, "needs_confirmation");
  const claimQueue = useFollowUpQueue(followUpKey, "to_claim");
  const confirmationRows = confirmationQueue.rows;
  const claimRows = claimQueue.rows;
  const reconciliationPreviewInput = reconcileDraft?.reviewReady && reconcileDraft.accountId && reconcileDraft.statementDate
    ? { accountId: reconcileDraft.accountId, statementDate: reconcileDraft.statementDate }
    : null;
  const reconciliationPreview = useApi<AccountReconciliationPreview | null>(
    reconciliationPreviewInput
      ? `${planId}:${reconciliationPreviewInput.accountId}:${reconciliationPreviewInput.statementDate}:${reconciliationPreviewGeneration}`
      : "reconciliation-preview-idle",
    () => reconciliationPreviewInput
      ? api.accountReconciliation(planId, reconciliationPreviewInput.accountId, reconciliationPreviewInput.statementDate)
      : Promise.resolve(null),
  );

  const fetchTransactionPage = (offset: number) => selectedAccountId
    ? api.accountTransactions(planId, selectedAccountId, { ...pageQuery, offset })
    : api.transactions(planId, { ...pageQuery, offset });

  // The register stays network-first. A cached first page is only ever a seed
  // under a fetch that is already running, never kept on a knowledge match, so
  // what is on screen is replaced as soon as the first rows report.
  const seedRegisterRows = (): Transaction[] => {
    const cached = readSlot<CachedRegisterPage>("register", isCachedRegisterPage);
    return cached && shouldUseCache(cached, cacheIdentity) && cached.data.listKey === listKey
      ? cached.data.transactions
      : [];
  };

  // The rows stay on screen while they are re-read; the fill below swaps in
  // the fresh ones. `filling` keeps "Load older" out of reach meanwhile.
  const refreshFirstPage = () => {
    requestVersionRef.current += 1;
    setPage((current) => ({ ...current, filling: true, loadingMore: false, error: null }));
    setRefreshGeneration((generation) => generation + 1);
  };

  /**
   * Re-reads everything a completed bulk register write can move: the visible
   * rows, the account balances behind the header, and — when the write can
   * change the reconciliation candidate set — the preview built from it.
   */
  const refreshAfterBulk = (kind: BulkWriteKind) => {
    refreshFirstPage();
    reload();
    if (bulkWriteTouchesReconciliation(kind)) {
      setReconciliationPreviewGeneration((generation) => generation + 1);
    }
  };

  /**
   * Runs one bulk register write under the mutation lock. The write has no
   * local patch to trust, so the register is always re-read afterwards, whether
   * the write settled, partly landed or threw.
   */
  const runBulkWrite = async (kind: BulkWriteKind, write: () => Promise<void>) => {
    if (rowEditRef.current.status !== "idle") {
      replaceRowEdit(idleRowEdit());
    }
    mutationLockRef.current = true;
    setWriteLocked(true);
    setMutationError(null);
    setMutationSuccess(null);
    try {
      await write();
    } catch (cause) {
      setMutationError(cause instanceof Error ? cause.message : String(cause));
    } finally {
      mutationLockRef.current = false;
      setWriteLocked(false);
      refreshAfterBulk(kind);
    }
  };

  // A layout effect so the first page is requested before the badge and pill
  // reads, which are ordinary effects: D1 answers one query at a time, and
  // the rows matter more than the counts beside them.
  useLayoutEffect(() => {
    let cancelled = false;
    const requestVersion = ++requestVersionRef.current;
    // Both captured before the first page is requested, never read again when
    // it resolves. Knowledge read afterwards could be higher than the rows
    // being stored are entitled to — a reload between the two would raise it —
    // and tagging rows with knowledge they predate is exactly what makes a
    // cache stale. Taken here, the tag is at or below the rows' true knowledge,
    // so a later equality check can only be conservative. The epoch makes the
    // same guarantee against a local write landing mid-fill.
    const knowledgeAtRequest = ledgerKnowledge;
    const epochAtRequest = currentCacheEpoch();
    // A refresh of the list already on screen (after a write) seeds from the
    // rows shown, with this session's patches applied, and replaces them only
    // once the fill completes. Rebuilding from empty unmounted the whole table
    // and rendered it again page by page.
    const refreshing = shownListKeyRef.current === listKey;
    shownListKeyRef.current = listKey;
    // Seeded rows render straight away: `loaded` is what puts the register on
    // screen instead of the loading panel. `filling` stays true, so the horizon
    // fill still owns the footer and "Load older" stays out of reach until the
    // real first page has replaced this one.
    const shown = refreshing ? patchedPage.filter((txn) => !txn.deleted) : [];
    const seeded = shown.length > 0 ? shown : seedRegisterRows();
    setPage({
      transactions: seeded,
      hasMore: false,
      nextOffset: null,
      loading: seeded.length === 0,
      filling: true,
      loadingMore: false,
      loaded: seeded.length > 0,
      error: null,
    });
    fillRegisterHorizon({
      today: todayIso(),
      accountId: selectedAccountId,
      fetchPage: fetchTransactionPage,
      isCurrent: () => !cancelled && requestVersion === requestVersionRef.current,
      onProgress: shown.length > 0 ? undefined : (update) => {
        setPage({
          transactions: update.transactions,
          hasMore: update.hasMore,
          nextOffset: update.nextOffset,
          loading: false,
          filling: !update.done,
          loadingMore: false,
          loaded: true,
          error: null,
        });
      },
    })
      .then((filled) => {
        if (!filled) {
          return;
        }
        // Only the first page. The horizon fill can run to several, and the
        // point of the seed is the first frame, not the whole register.
        const firstPage = filled.transactions.slice(0, REGISTER_PAGE_SIZE);
        writeSlot("register", cacheIdentity, knowledgeAtRequest, {
          listKey,
          transactions: firstPage,
          hasMore: filled.hasMore || filled.transactions.length > firstPage.length,
          nextOffset: filled.nextOffset,
        }, epochAtRequest);
        setPage({
          transactions: filled.transactions,
          hasMore: filled.hasMore,
          nextOffset: filled.nextOffset,
          loading: false,
          filling: false,
          loadingMore: false,
          loaded: true,
          error: null,
        });
      })
      .catch((error: Error) => {
        if (!cancelled && requestVersion === requestVersionRef.current) {
          setPage({ transactions: [], hasMore: false, nextOffset: null, loading: false, filling: false, loadingMore: false, loaded: false, error: error.message });
        }
      });
    return () => {
      cancelled = true;
    };
  }, [listKey, refreshGeneration]);

  useEffect(() => {
    setReplacements((current) => retainInFlightPatches(current, clearedInFlightRef.current));
    setDeletedIds(new Set());
    setOlderTap(null);
    replaceRowEdit(idleRowEdit());
    const empty = emptyApprovalSession();
    approvalSessionRef.current = empty;
    setApprovalSession(empty);
  }, [listKey, refreshGeneration]);

  useEffect(() => {
    setClearedOverlays((current) => {
      if (current.size === 0) return current;
      const next = reconcileClearedOverlays(
        current,
        [page.transactions, approvalQueue.data ?? []],
        clearedInFlightRef.current,
      );
      if (next.size === current.size) {
        let same = true;
        for (const [id, cleared] of next) {
          if (current.get(id) !== cleared) {
            same = false;
            break;
          }
        }
        if (same) return current;
      }
      return next;
    });
  }, [approvalQueue.data, page.transactions, searchPage.transactions]);

  const searchQueryParams = (offset: number) => ({
    q: registerQuery?.raw,
    since_date: filters.from,
    until_date: fetchUntilDate,
    limit: REGISTER_PAGE_SIZE,
    offset,
  });

  useEffect(() => {
    const q = registerQuery?.raw;
    if (!q || queueMode) {
      searchVersionRef.current += 1;
      setSearchPage({
        query: "",
        transactions: [],
        hasMore: false,
        nextOffset: null,
        loading: false,
        loadingMore: false,
        error: null,
      });
      return;
    }
    let cancelled = false;
    const version = ++searchVersionRef.current;
    setSearchPage({
      query: q,
      transactions: [],
      hasMore: false,
      nextOffset: null,
      loading: true,
      loadingMore: false,
      error: null,
    });
    const params = searchQueryParams(0);
    const request = selectedAccountId
      ? api.accountTransactions(planId, selectedAccountId, params)
      : api.transactions(planId, params);
    request
      .then((result) => {
        if (cancelled || version !== searchVersionRef.current) {
          return;
        }
        setSearchPage({
          query: q,
          transactions: result.transactions,
          hasMore: result.has_more,
          nextOffset: result.next_offset,
          loading: false,
          loadingMore: false,
          error: null,
        });
      })
      .catch((error: Error) => {
        if (cancelled || version !== searchVersionRef.current) {
          return;
        }
        setSearchPage({
          query: q,
          transactions: [],
          hasMore: false,
          nextOffset: null,
          loading: false,
          loadingMore: false,
          error: error.message,
        });
      });
    return () => {
      cancelled = true;
    };
  }, [fetchUntilDate, filters.from, planId, registerQuery?.raw, selectedAccountId, queueMode, refreshGeneration]);

  const loadOlder = async ({ freshWalk = false }: { freshWalk?: boolean } = {}) => {
    if (registerQuery && !queueMode) {
      if (searchPage.loadingMore || !searchPage.hasMore || searchPage.nextOffset === null) {
        return;
      }
      const requestedOffset = searchPage.nextOffset;
      const version = searchVersionRef.current;
      setSearchPage((current) => ({ ...current, loadingMore: true, error: null }));
      try {
        const params = searchQueryParams(requestedOffset);
        const older = selectedAccountId
          ? await api.accountTransactions(planId, selectedAccountId, params)
          : await api.transactions(planId, params);
        setSearchPage((current) => version !== searchVersionRef.current || current.nextOffset !== requestedOffset
          ? current
          : {
            ...current,
            transactions: [
              ...current.transactions,
              ...older.transactions.filter((transaction) => !current.transactions.some((loaded) => loaded.id === transaction.id)),
            ],
            hasMore: older.has_more,
            nextOffset: older.next_offset,
            loadingMore: false,
            error: null,
          });
      } catch (error) {
        setSearchPage((current) => version !== searchVersionRef.current || current.nextOffset !== requestedOffset
          ? current
          : { ...current, loadingMore: false, error: (error as Error).message });
      }
      return;
    }
    if (page.loadingMore || !page.hasMore || page.nextOffset === null) return;
    const requestedOffset = page.nextOffset;
    const requestVersion = requestVersionRef.current;
    const tap = {
      viewKey: olderTapViewKey,
      rowCount: rows.length,
      loads: !freshWalk && olderTap?.viewKey === olderTapViewKey && olderTap.rowCount === rows.length ? olderTap.loads + 1 : 1,
    };
    setPage((current) => ({ ...current, loadingMore: true, error: null }));
    try {
      const older = await fetchTransactionPage(requestedOffset);
      setPage((current) => requestVersion !== requestVersionRef.current || current.nextOffset !== requestedOffset
        ? current
        : {
            ...current,
            transactions: [...current.transactions, ...older.transactions.filter((transaction) => !current.transactions.some((loaded) => loaded.id === transaction.id))],
            hasMore: older.has_more,
            nextOffset: older.next_offset,
            loadingMore: false,
            error: null,
          });
      if (requestVersion === requestVersionRef.current) {
        setOlderTap(tap);
      }
    } catch (error) {
      setPage((current) => requestVersion !== requestVersionRef.current || current.nextOffset !== requestedOffset
        ? current
        : { ...current, loadingMore: false, error: (error as Error).message });
    }
  };

  const toggleCleared = async (transaction: Transaction, options: { refresh?: boolean } = {}): Promise<boolean> => {
    if (mutationLockRef.current || (transaction.cleared !== "uncleared" && transaction.cleared !== "cleared")) return false;
    if (clearedInFlightRef.current.has(transaction.id)) return false;
    const cleared = transaction.cleared === "cleared" ? "uncleared" : "cleared";
    // Clearing an uncleared row confirms its amount on the server too.
    const overlay = { ...transaction, cleared, ...(cleared === "cleared" ? { needs_confirmation: false } : {}) };
    clearedInFlightRef.current.add(transaction.id);
    setClearedOverlays((current) => new Map(current).set(transaction.id, cleared));
    setReplacements((current) => new Map(current).set(transaction.id, overlay));
    setMutatingId(transaction.id);
    setMutationError(null);
    setMutationSuccess(null);
    try {
      const updated = await api.updateTransactionCleared(planId, transaction.id, transaction.cleared, cleared);
      setReplacements((current) => new Map(current).set(updated.id, updated));
      setDeepLinkedTransaction((current) => applyDeepLinkedTransactionMutation(current, updated.id, updated));
      if (options.refresh !== false) {
        reload();
        setReconciliationPreviewGeneration((generation) => generation + 1);
      }
      return true;
    } catch (cause) {
      setClearedOverlays((current) => {
        const next = new Map(current);
        next.delete(transaction.id);
        return next;
      });
      setReplacements((current) => new Map(current).set(transaction.id, transaction));
      setMutationError(cause instanceof Error ? cause.message : String(cause));
      return false;
    } finally {
      clearedInFlightRef.current.delete(transaction.id);
      setMutatingId((current) => (current === transaction.id ? null : current));
    }
  };

  /** Accepts an estimated amount as it stands. */
  const confirmAmount = async (transaction: Transaction): Promise<void> => {
    if (mutationLockRef.current || transaction.needs_confirmation !== true) return;
    setReplacements((current) => new Map(current).set(transaction.id, { ...transaction, needs_confirmation: false }));
    setMutatingId(transaction.id);
    setMutationError(null);
    setMutationSuccess(null);
    try {
      const updated = await api.updateTransaction(planId, transaction.id, { needs_confirmation: false });
      setReplacements((current) => new Map(current).set(updated.id, updated));
      setDeepLinkedTransaction((current) => applyDeepLinkedTransactionMutation(current, updated.id, updated));
      setMutationSuccess(confirmedMessage(updated.payee_name ?? transaction.payee_name));
      reload();
    } catch (cause) {
      setReplacements((current) => new Map(current).set(transaction.id, transaction));
      setMutationError(cause instanceof Error ? cause.message : String(cause));
    } finally {
      setMutatingId((current) => (current === transaction.id ? null : current));
    }
  };

  const deleteTransaction = async (transaction: Transaction, options: { refresh?: boolean } = {}): Promise<boolean> => {
    if (mutationLockRef.current) return false;
    setMutatingId(transaction.id);
    setMutationError(null);
    setMutationSuccess(null);
    try {
      const deleted = await api.deleteTransaction(planId, transaction.id, transaction.approved ? undefined : false);
      const removed = new Set([
        ...deletedIdsForRemoval(transaction),
        ...(deleted.id ? deletedIdsForRemoval(deleted) : []),
      ]);
      const mirror = {
        id: deleted.id || transaction.id,
        parent_transaction_id: deleted.parent_transaction_id ?? transaction.parent_transaction_id,
        transfer_transaction_id: deleted.transfer_transaction_id ?? transaction.transfer_transaction_id,
      };
      setDeletedIds((current) => new Set([...current, ...removed]));
      setDeepLinkedTransaction((current) => applyDeepLinkedTransactionMutation(current, transaction.id, "deleted"));
      setReplacements((current) => {
        const byId = new Map<string, Transaction>();
        for (const row of page.transactions) {
          byId.set(row.id, row);
        }
        for (const row of approvalQueue.data ?? []) {
          byId.set(row.id, row);
        }
        for (const [id, row] of current) {
          byId.set(id, row);
        }
        const parent = unlinkSplitMirrorParent([...byId.values()], mirror);
        return parent ? new Map(current).set(parent.id, parent) : current;
      });
      setPendingDeletion((current) => (current && removed.has(current.id) ? null : current));
      const session = rowEditRef.current;
      if (session.status !== "idle" && removed.has(rowId(session.row))) {
        replaceRowEdit(idleRowEdit());
      }
      if (options.refresh !== false) {
        reload();
        setReconciliationPreviewGeneration((generation) => generation + 1);
      }
      return true;
    } catch (cause) {
      setMutationError(cause instanceof Error ? cause.message : String(cause));
      return false;
    } finally {
      setMutatingId((current) => (current === transaction.id ? null : current));
    }
  };

  const openCompose = () => {
    if (!canCompose) {
      return;
    }
    // The inline row is a desktop table row; a phone gets the stacked form.
    if (isPhone) {
      navigate(addEntryHref(lockedComposeAccount?.id));
      return;
    }
    if (rowEditRef.current.status === "editing") {
      replaceRowEdit(idleRowEdit());
    }
    setCompose((current) => reduceCompose(current, {
      type: "open",
      accountId: lockedComposeAccount?.id ?? "",
    }));
    setComposeFocus((nonce) => nonce + 1);
    setMutationError(null);
    setMutationSuccess(null);
  };

  // A row being moved offers the flag names of the account it is moving to.
  const flagAccountId = (txn: Transaction) =>
    rowEdit.status !== "idle" && rowEdit.row.kind === "posted" && rowEdit.row.transaction.id === txn.id && rowEdit.draft.accountId
      ? rowEdit.draft.accountId
      : txn.account_id;

  // The add row, or Quick entry on a phone; neither copy holds split lines yet.
  const duplicateFor = (txn: Transaction) => {
    if (!canCompose || txn.subtransactions?.length) return undefined;
    // A categorised transfer (to a tracking account) would lose its category:
    // neither the add row nor Quick entry gives a transfer one.
    if (txn.transfer_account_id && txn.category_id) return undefined;
    if (lockedComposeAccount && lockedComposeAccount.id !== txn.account_id) return undefined;
    const open = (id: string | null) => accounts.some((account) => account.id === id && !account.closed);
    if (!open(txn.account_id) || (txn.transfer_account_id && !open(txn.transfer_account_id))) return undefined;
    if (isPhone) return () => navigate("/add", { state: { copy: quickEntryCopy(txn) } });
    return () => {
      replaceRowEdit(idleRowEdit());
      setCompose((current) => reduceCompose(current, { type: "open-draft", draft: duplicateComposeDraft(txn) }));
      setComposeFocus((nonce) => nonce + 1);
      setMutationError(null);
      setMutationSuccess(null);
    };
  };

  // Leaving the editor answers the question too.
  useEffect(() => {
    if (rowEdit.status === "idle") setPendingReconciledSave(null);
  }, [rowEdit.status]);

  const dispatchRowEdit = (action: RegisterRowEditAction) => {
    replaceRowEdit(reduceRowEdit(rowEditRef.current, action));
  };

  const commitRowEdit = async (options: { approve: boolean; reconciledConfirmed?: boolean }) => {
    const session = rowEditRef.current;
    if (session.status !== "editing" || mutationLockRef.current) {
      return;
    }
    const plan = planRowCommit(session.row, session.draft, payees.data ?? [], options);
    const repeat = session.row.kind === "posted" ? session.draft.repeat ?? "never" : "never";
    if (plan.kind === "unchanged" && repeat === "never") {
      dispatchRowEdit({ type: "cancel" });
      return;
    }
    if (plan.kind === "invalid") {
      dispatchRowEdit({
        type: "invalid",
        message: plan.message,
        focus: focusForRowError(plan.message, session.row, session.draft, payees.data ?? []),
      });
      return;
    }
    const saved = session.row.kind === "posted" ? session.row.transaction : session.row.parent;
    if (plan.kind === "patch" && !options.reconciledConfirmed && changesReconciliationGraph(saved, plan.input, payees.data ?? [])) {
      const linked = linkedTransferIds(saved);
      let reconciled = saved.cleared === "reconciled";
      for (const id of linked) {
        if (reconciled) break;
        const loaded = page.transactions.find((txn) => txn.id === id)
          ?? await api.transaction(planId, id).catch(() => null);
        reconciled = loaded?.cleared === "reconciled";
      }
      if (reconciled) {
        reconciledSaveReturnRef.current = document.activeElement instanceof HTMLElement && document.activeElement !== document.body
          ? document.activeElement
          : null;
        setPendingReconciledSave({ approve: options.approve });
        return;
      }
    }
    setPendingReconciledSave(null);
    reconciledSaveReturnRef.current = null;
    mutationLockRef.current = true;
    setWriteLocked(true);
    setMutatingId(rowId(session.row));
    setMutationError(null);
    setMutationSuccess(null);
    dispatchRowEdit({ type: "committing" });
    try {
      const updated = plan.kind === "patch" ? await api.updateTransaction(planId, plan.transactionId, plan.input) : saved;
      setReplacements((current) => new Map(current).set(updated.id, updated));
      setDeepLinkedTransaction((current) => applyDeepLinkedTransactionMutation(current, updated.id, updated));
      const prior = session.row.kind === "posted" ? session.row.transaction : session.row.parent;
      const priorMirrors = [
        prior.transfer_transaction_id,
        ...(prior.subtransactions ?? []).map((line) => line.transfer_transaction_id),
      ].filter((id): id is string => Boolean(id));
      const nextMirrors = new Set([
        updated.transfer_transaction_id,
        ...(updated.subtransactions ?? []).map((line) => line.transfer_transaction_id),
      ].filter((id): id is string => Boolean(id)));
      const dropped = priorMirrors.filter((id) => !nextMirrors.has(id));
      if (dropped.length > 0) {
        setDeletedIds((current) => new Set([...current, ...dropped]));
      }
      reload();
      refreshFirstPage();
      setReconciliationPreviewGeneration((generation) => generation + 1);
      // The schedule is built from the row as the server saved it, so payee
      // IDs and split lines are settled. A refusal keeps the row open with the
      // reason; saving again retries only the schedule.
      let repeats = "";
      if (repeat !== "never") {
        let input: ScheduledTransactionInput | null;
        try {
          const named = await Promise.all(unresolvedRepeatPayees(updated).map((name) => api.createPayee(planId, name)));
          input = repeatScheduleInput(updated, repeat, today, new Map(named.map((payee) => [payee.name.trim(), payee.id])));
          if (input) await api.createScheduledTransaction(planId, input, `repeat-${crypto.randomUUID()}`);
          setScheduleGeneration((generation) => generation + 1);
          reload();
        } catch (cause) {
          const reason = cause instanceof Error ? cause.message : String(cause);
          dispatchRowEdit({
            type: "failed",
            message: plan.kind === "patch" ? `Saved, but the repeat was not added: ${reason}` : `The repeat was not added: ${reason}`,
          });
          return;
        }
        if (input?.date_next) repeats = ` Repeats ${scheduleRecurrence(repeat).toLowerCase()} from ${formatDate(input.date_next)}.`;
      }
      const savedName = (updated.payee_name ?? session.draft.payeeName).trim() || "Entry";
      // A moved row may leave this list, so the message says where it went.
      const movedTo = updated.account_id !== prior.account_id
        ? ` to ${accounts.find((account) => account.id === updated.account_id)?.name ?? updated.account_name}`
        : "";
      setMutationSuccess(
        dateInRegisterWindow(updated.date, filters.from, filters.to, today)
          ? `${savedName} saved${movedTo}.${repeats}`
          : `${savedName} saved${movedTo}. It is outside this date range.${repeats}`,
      );
      refocusRowIdRef.current = registerRowDomId(session.row);
      setBloomIds([registerRowDomId(session.row)]);
      dispatchRowEdit({ type: "committed" });
    } catch (cause) {
      dispatchRowEdit({
        type: "failed",
        message: cause instanceof Error ? cause.message : String(cause),
      });
    } finally {
      mutationLockRef.current = false;
      setWriteLocked(false);
      setMutatingId(null);
    }
  };

  const saveCompose = async (keepOpen: boolean) => {
    if (compose.status !== "open" || mutationLockRef.current) {
      return;
    }
    const result = composePayload(compose.draft, payees.data ?? []);
    if (!result.ok) {
      setCompose((current) => reduceCompose(current, { type: "failed", error: result.error }));
      return;
    }
    mutationLockRef.current = true;
    setWriteLocked(true);
    setMutatingId("compose");
    setMutationError(null);
    setMutationSuccess(null);
    setCompose((current) => reduceCompose(current, { type: "saving" }));
    try {
      const transaction = await api.quickEntry(result.input);
      reload();
      setPage((current) => {
        if (!current.loaded || current.transactions.some((row) => row.id === transaction.id)) {
          return current;
        }
        if (!registerAccountIds.has(transaction.account_id) || !dateInRegisterWindow(transaction.date, filters.from, filters.to, today)) {
          return current;
        }
        return { ...current, transactions: [transaction, ...current.transactions] };
      });
      setReconciliationPreviewGeneration((generation) => generation + 1);
      const savedName = !result.input.category_id && transaction.category_name
        ? `${transaction.payee_name ?? "Entry"} (categorised as ${transaction.category_name})`
        : transaction.payee_name ?? "Entry";
      setMutationSuccess(
        dateInRegisterWindow(transaction.date, filters.from, filters.to, today)
          ? `${savedName} saved.`
          : `${savedName} saved. It is outside this date range.`,
      );
      setCompose((current) => reduceCompose(current, { type: "saved", keepOpen }));
      if (keepOpen) {
        setComposeFocus((nonce) => nonce + 1);
      }
    } catch (cause) {
      setCompose((current) => reduceCompose(current, {
        type: "failed",
        error: cause instanceof Error ? cause.message : String(cause),
      }));
    } finally {
      mutationLockRef.current = false;
      setWriteLocked(false);
      setMutatingId(null);
    }
  };

  const openReconcile = () => {
    setReconcileDraft({
      accountId: selectedAccount?.id ?? "",
      statementDate: todayIso(),
      statementBalance: "",
      // A card's statement is below zero here, so it starts the way the account's cleared balance points.
      statementBelowZero: (selectedAccount?.cleared_balance ?? 0) < 0,
      operationSeed: crypto.randomUUID(),
      reviewReady: false,
      confirmationChecked: false,
      mismatch: null,
    });
    setMutationError(null);
    setMutationSuccess(null);
    setReconciliationPreviewGeneration((generation) => generation + 1);
  };

  const updateReconcile = (patch: Partial<ReconcileDraft>) => {
    setReconcileDraft((current) => current
      ? {
          ...current,
          ...patch,
          reviewReady: false,
          confirmationChecked: false,
          mismatch: null,
        }
      : current);
    setMutationError(null);
    setMutationSuccess(null);
    setReconciliationPreviewGeneration((generation) => generation + 1);
  };

  const reviewReconciliation = () => {
    if (!reconcileDraft) return;
    const statementBalance = statementBalanceOf(reconcileDraft);
    if (!reconcileDraft.accountId) {
      setMutationError("Choose the account you want to reconcile.");
      return;
    }
    if (!reconcileDraft.statementDate) {
      setMutationError("Choose the statement date.");
      return;
    }
    if (statementBalance === null) {
      setMutationError("Enter the exact statement balance, with no more decimal places than the currency uses.");
      return;
    }
    setMutationError(null);
    setMutationSuccess(null);
    setReconcileDraft((current) => current ? { ...current, reviewReady: true, mismatch: null } : current);
    setReconciliationPreviewGeneration((generation) => generation + 1);
  };

  const submitReconciliation = async () => {
    if (!reconcileDraft) return;
    const statementBalance = statementBalanceOf(reconcileDraft);
    if (statementBalance === null) {
      setMutationError("Enter the exact statement balance, with no more decimal places than the currency uses.");
      return;
    }
    const preview = reconciliationPreviewData;
    const difference = preview ? statementBalance - preview.projected_reconciled_balance : null;
    if (!reconcileDraft.reviewReady || !reconcileDraft.confirmationChecked || reconciliationPreview.loading || reconciliationPreview.error || difference !== 0) {
      setMutationError("Wait for a matching reconciliation preview, then confirm it before continuing.");
      return;
    }
    if (mutationLockRef.current) return;

    const mutationId = `reconcile:${reconcileDraft.accountId}`;
    mutationLockRef.current = true;
    requestVersionRef.current += 1;
    setWriteLocked(true);
    setMutatingId(mutationId);
    setMutationError(null);
    setMutationSuccess(null);
    try {
      const result = await api.reconcileAccount(
        planId,
        reconcileDraft.accountId,
        reconcileDraft.statementDate,
        statementBalance,
        reconciliationKey(reconcileDraft.accountId, reconcileDraft.statementDate, statementBalance, reconcileDraft.operationSeed),
      );
      setReconcileDraft(null);
      reload();
      refreshFirstPage();
      setMutationSuccess(reconciliationSuccess(result));
    } catch (cause) {
      refreshFirstPage();
      if (cause instanceof ApiError && cause.status === 409 && cause.code === "reconciliation_mismatch" && isReconciliationMismatchDetail(cause.detail)) {
        const mismatch = cause.detail;
        setReconcileDraft((current) => current ? { ...current, mismatch } : current);
        setReconciliationPreviewGeneration((generation) => generation + 1);
        setMutationError(null);
      } else {
        setMutationError(cause instanceof Error ? cause.message : String(cause));
      }
    } finally {
      mutationLockRef.current = false;
      setWriteLocked(false);
      setMutatingId(null);
    }
  };

  const wantsUncategorised = filters.categoryIds.includes(UNCATEGORISED_CATEGORY_ID);
  const categoryIds = useMemo(
    () => new Set(filters.categoryIds.filter((categoryId) => categoryId !== UNCATEGORISED_CATEGORY_ID)),
    [filters.categoryIds],
  );

  const patchedQueue = useMemo(
    () =>
      applyClearedOverlays(
        applyRegisterPatches(approvalQueue.data ?? [], replacements, deletedIds).map((txn) =>
          !txn.approved && rowLooksApproved(txn, approvalSession) ? { ...txn, approved: true } : txn,
        ),
        clearedOverlays,
      ),
    [approvalQueue.data, approvalSession, clearedOverlays, deletedIds, replacements],
  );
  const patchedConfirmationQueue = useMemo(
    () => applyClearedOverlays(applyRegisterPatches(confirmationRows ?? [], replacements, deletedIds), clearedOverlays),
    [clearedOverlays, confirmationRows, deletedIds, replacements],
  );
  const toConfirmCount = useMemo(
    () => patchedConfirmationQueue.filter(
      (txn) => !txn.deleted && txn.needs_confirmation === true && registerAccountIds.has(txn.account_id),
    ).length,
    [patchedConfirmationQueue, registerAccountIds],
  );
  const patchedClaimQueue = useMemo(
    () => applyClearedOverlays(applyRegisterPatches(claimRows ?? [], replacements, deletedIds), clearedOverlays),
    [claimRows, clearedOverlays, deletedIds, replacements],
  );
  const toClaimCount = useMemo(
    () => patchedClaimQueue.filter(
      (txn) => !txn.deleted && txn.claim_status === "to_claim" && registerAccountIds.has(txn.account_id),
    ).length,
    [patchedClaimQueue, registerAccountIds],
  );
  const patchedPage = useMemo(
    () =>
      applyClearedOverlays(
        applyRegisterPatches(page.transactions, replacements, deletedIds).map((txn) =>
          !txn.approved && rowLooksApproved(txn, approvalSession) ? { ...txn, approved: true } : txn,
        ),
        clearedOverlays,
      ),
    [approvalSession, clearedOverlays, deletedIds, page.transactions, replacements],
  );
  const patchedSearch = useMemo(
    () =>
      applyClearedOverlays(
        applyRegisterPatches(searchPage.transactions, replacements, deletedIds).map((txn) =>
          !txn.approved && rowLooksApproved(txn, approvalSession) ? { ...txn, approved: true } : txn,
        ),
        clearedOverlays,
      ),
    [approvalSession, clearedOverlays, deletedIds, replacements, searchPage.transactions],
  );
  const inScope = useMemo(
    () =>
      (unapprovedOnly ? patchedQueue : toConfirmOnly ? patchedConfirmationQueue : toClaimOnly ? patchedClaimQueue : patchedPage)
        .filter((txn) => !txn.deleted)
        .filter((txn) => registerAccountIds.has(txn.account_id))
        .filter((txn) => queueMode || dateInRegisterWindow(txn.date, filters.from, filters.to, today)),
    [filters.from, filters.to, patchedClaimQueue, patchedConfirmationQueue, patchedPage, patchedQueue, queueMode, registerAccountIds, today, toClaimOnly, toConfirmOnly, unapprovedOnly],
  );

  const uncategorisedCount = useMemo(() => inScope.filter(hasUncategorisedLine).length, [inScope]);
  // Rows the user has already dealt with here, which no server count taken
  // before them can know about.
  const resolvedIds = useMemo(() => {
    const ids = new Set(approvalSession.confirmed);
    // Rejecting a row awaiting approval takes it off the badge; deleting an
    // already-approved transaction was never on it and must not.
    const awaitingApproval = new Set(
      [...page.transactions, ...(approvalQueue.data ?? [])]
        .filter((transaction) => !transaction.approved)
        .map((transaction) => transaction.id),
    );
    for (const id of deletedIds) {
      if (awaitingApproval.has(id)) ids.add(id);
    }
    return ids;
  }, [approvalQueue.data, approvalSession, deletedIds, page.transactions]);
  const resolvedIdsRef = useRef<ReadonlySet<string>>(resolvedIds);
  resolvedIdsRef.current = resolvedIds;
  // Re-baselined whenever a fresh count lands, because that count already
  // reflects everything resolved up to that moment.
  const [resolvedWhenCounted, setResolvedWhenCounted] = useState<ReadonlySet<string>>(() => new Set());
  useEffect(() => {
    if (unapprovedCountQuery.data) setResolvedWhenCounted(resolvedIdsRef.current);
  }, [unapprovedCountQuery.data]);

  // The flow and category filters a drill-down narrows the register with.
  // Report lines (a transaction, or each of its split lines) are judged one
  // at a time, as the reports do: a Spending drill-down (`flow=outflow`) and
  // the Uncategorised list take outflows, Income v spending (`flow=activity`)
  // takes both signs, and each leaves out uncategorised transfer legs.
  const narrowsLines = Boolean(flow) || filters.categoryIds.length > 0;
  const lineInView = (line: ReportLine): boolean => {
    // Income v spending asks for both signs, Uncategorised included.
    const outflowOnly = flow === "outflow" || (wantsUncategorised && flow !== "activity");
    if (outflowOnly && line.amount >= 0) return false;
    if ((flow || wantsUncategorised) && !countsInReports(line)) return false;
    if (!filters.categoryIds.length) return true;
    return (line.category_id !== null && categoryIds.has(line.category_id))
      || (wantsUncategorised && line.category_id === null && !line.transfer_account_id);
  };
  // A row shows when any of its lines counts, whatever its own total's sign.
  const inRegisterView = (txn: Transaction): boolean => !narrowsLines || reportLines(txn).some(lineInView);
  // Row-exact only once the approval flow has actually loaded the queue.
  const queueRowCount = useMemo(
    () =>
      approvalQueue.data === null
        ? null
        : patchedQueue.filter(
            (transaction) => !transaction.deleted && registerAccountIds.has(transaction.account_id) && !transaction.approved
              && inRegisterView(transaction),
          ).length,
    [approvalQueue.data, categoryIds, filters.categoryIds.length, flow, patchedQueue, registerAccountIds, wantsUncategorised],
  );
  const unapprovedCount = unapprovedBadgeCount(
    queueRowCount,
    unapprovedCountQuery.data?.count ?? null,
    resolvedSinceCount(resolvedIds, resolvedWhenCounted),
  );

  const normallyScopedRows = useMemo(() => {
    return inScope
      .filter((txn) => !unapprovedOnly || !txn.approved)
      .filter((txn) => matchesFollowUp(txn, followUpOnly))
      .filter(inRegisterView)
      .sort((a, b) => (a.date < b.date ? 1 : a.date > b.date ? -1 : 0));
  }, [categoryIds, filters.categoryIds.length, flow, followUpOnly, inScope, unapprovedOnly, wantsUncategorised]);

  const deepLinkKey = deepLink.kind === "valid" && deepLink.link.planId === planId
    ? `${planId}:${deepLink.link.transactionId}:${deepLink.link.subtransactionId ?? ""}`
    : null;
  const forcedTransaction = useMemo(() => {
    if (!deepLinkKey || deepLinkedTransaction.key !== deepLinkKey) return null;
    const direct = deepLinkedTransaction.transaction;
    if (!direct) return null;
    const projected = applyClearedOverlays(
      applyRegisterPatches([direct], replacements, deletedIds),
      clearedOverlays,
    )[0];
    return deepLinkedTransactionForRegister(
      projected,
      Boolean(projected && rowLooksApproved(projected, approvalSession)),
    );
  }, [approvalSession, clearedOverlays, deepLinkKey, deepLinkedTransaction, deletedIds, replacements]);
  const scopedRows = useMemo(
    () => mergeDeepLinkedTransaction(normallyScopedRows, forcedTransaction)
      .sort((a, b) => (a.date < b.date ? 1 : a.date > b.date ? -1 : 0)),
    [forcedTransaction, normallyScopedRows],
  );
  const deepLinkedTransactionId = forcedTransaction?.id ?? null;

  const editingRowId = rowEdit.status === "idle" ? null : rowId(rowEdit.row);
  // A split being edited from its own row shows its lines there instead.
  const splitEditorId = rowEdit.status !== "idle" && rowEdit.row.kind === "posted" ? rowEdit.row.transaction.id : null;
  const applyRowFilters = (rows: Transaction[]) => {
    return rows
      .filter((txn) => !txn.deleted)
      .filter((txn) => registerAccountIds.has(txn.account_id))
      .filter((txn) => queueMode || dateInRegisterWindow(txn.date, filters.from, filters.to, today))
      .filter((txn) => !unapprovedOnly || !txn.approved)
      .filter((txn) => matchesFollowUp(txn, followUpOnly))
      .filter(inRegisterView);
  };
  const matchedRows = useMemo(() => {
    const localMatches = scopedRows.filter((txn) => {
      if ((editingRowId && txn.id === editingRowId) || txn.id === deepLinkedTransactionId) {
        return true;
      }
      return transactionMatchesQuery(registerQuery, txn);
    });
    if (!registerQuery) {
      return scopedRows;
    }
    if (queueMode) {
      return localMatches;
    }
    return mergeSearchRows(localMatches, applyRowFilters(patchedSearch));
  }, [
    categoryIds,
    deepLinkedTransactionId,
    editingRowId,
    filters.categoryIds.length,
    filters.from,
    filters.to,
    flow,
    patchedSearch,
    registerAccountIds,
    registerQuery,
    scopedRows,
    today,
    queueMode,
    followUpOnly,
    unapprovedOnly,
    wantsUncategorised,
  ]);
  // Posted rows after today wait under Scheduled, unless the chosen range
  // itself reaches past today: then the rows inside it are listed and
  // counted, as the report that linked here counts them.
  const listsRow = (txn: Transaction) => txn.id === deepLinkedTransactionId
    || !isUpcomingRegisterDate(txn.date, today)
    || (filters.to !== undefined && filters.to > today && txn.date <= filters.to);
  const rows = useMemo(
    () => matchedRows.filter(listsRow),
    [deepLinkedTransactionId, filters.to, matchedRows, today],
  );
  // A linked row outside the filters is listed so it can be found, but the
  // footer describes the filtered list, not the row the link added.
  const linkedOutsideFilters = forcedTransaction !== null
    && !normallyScopedRows.some((txn) => txn.id === forcedTransaction.id);
  const footerRows = useMemo(
    () => (linkedOutsideFilters ? rows.filter((txn) => txn.id !== forcedTransaction?.id) : rows),
    [forcedTransaction, linkedOutsideFilters, rows],
  );
  const postedFutureRows = useMemo(
    () => matchedRows.filter((txn) => !listsRow(txn)),
    [deepLinkedTransactionId, filters.to, matchedRows, today],
  );
  // Upcoming schedules belong to a range with no end or one that reaches
  // today; a range that ended earlier has nothing scheduled in it.
  const rangeEndedBeforeToday = filters.to !== undefined && filters.to < today;
  const visibleSchedules = useMemo(() => {
    if (queueMode || rangeEndedBeforeToday) {
      return [];
    }
    const query = registerQuery;
    return activeSchedulesForScope(schedules.data ?? [], registerAccountIds).filter((schedule) => {
      if (filters.categoryIds.length) {
        const matchesCategory =
          (typeof schedule.category_id === "string" && categoryIds.has(schedule.category_id))
          || schedule.subtransactions?.some((line) => typeof line.category_id === "string" && categoryIds.has(line.category_id));
        const uncategorised = !schedule.category_id && !schedule.transfer_account_id
          && !(schedule.subtransactions?.some((line) => line.category_id || line.transfer_account_id));
        if (!matchesCategory && !(wantsUncategorised && uncategorised)) {
          return false;
        }
      }
      if (!query) {
        return true;
      }
      const accountName = accounts.find((account) => account.id === schedule.account_id)?.name;
      const payeeName = schedule.payee_name ?? (schedule.payee_id ? payees.data?.find((payee) => payee.id === schedule.payee_id)?.name : undefined);
      return matchesRegisterQuery(query, fieldsFromSchedule(schedule, { accountName, payeeName }));
    });
  }, [accounts, categoryIds, filters.categoryIds.length, payees.data, rangeEndedBeforeToday, registerAccountIds, registerQuery, schedules.data, queueMode, wantsUncategorised]);
  const scheduledDisclosureCount = postedFutureRows.length + visibleSchedules.length;
  const showScheduledDisclosure = scheduledDisclosureCount > 0 || (Boolean(schedules.error) && !rangeEndedBeforeToday);

  const confirmationRowsPending = (toConfirmOnly && confirmationRows === null) || (toClaimOnly && claimRows === null);
  useEffect(() => {
    if (confirmationRowsPending) return;
    const present = new Set(scopedRows.map((txn) => txn.id));
    if (sessionRowGone(rowEdit, present)) {
      replaceRowEdit(idleRowEdit());
    }
  }, [confirmationRowsPending, rowEdit, scopedRows]);

  const eligibleIds = useMemo(
    () => eligibleApprovalIds(matchedRows, approvalSession),
    [approvalSession, matchedRows],
  );
  const selectableRows = useMemo(
    () => rows.filter((txn) => !txn.deleted),
    [rows],
  );
  const selectionRows = useMemo(() => selectableRows.map((txn) => ({ id: txn.id })), [selectableRows]);
  const dispatchSelection = (intent: RegisterSelectionIntent) => {
    setSelection((current) => reduceSelection(current, selectionRows, intent, listKey));
  };
  const selectedRowIds = useMemo(
    () => selectedIds(selection, selectionRows, listKey),
    [listKey, selection, selectionRows],
  );
  const selectedRowIdSet = useMemo(() => new Set(selectedRowIds), [selectedRowIds]);
  const selectedRows = useMemo(
    () => selectableRows.filter((txn) => selectedRowIdSet.has(txn.id)),
    [selectableRows, selectedRowIdSet],
  );
  const selectedUnapprovedIds = useMemo(
    () => selectedRows.filter((txn) => !txn.approved).map((txn) => txn.id),
    [selectedRows],
  );
  // The bulk bar's menus and buttons go with the selection a bulk write
  // clears, so focus stays in the register rather than dropping to <body>.
  const bulkBarOpen = selectedRows.length > 0;
  const bulkBarWasOpen = useRef(false);
  useEffect(() => {
    if (bulkBarOpen) {
      bulkBarWasOpen.current = true;
      return;
    }
    if (!bulkBarWasOpen.current) return;
    bulkBarWasOpen.current = false;
    if (document.activeElement === null || document.activeElement === document.body) {
      selectAllFallback()?.focus({ preventScroll: true });
    }
  }, [bulkBarOpen]);
  const selectionHeader = useMemo(
    () => headerState(selection, selectionRows, listKey),
    [listKey, selection, selectionRows],
  );

  const approveMany = async (transactionIds: readonly string[]) => {
    const plan = planApproval(transactionIds, matchedRows, approvalSessionRef.current);
    if (mutationLockRef.current || !plan) return;
    const plannedIds = plan.flat();
    const started = beginApproval(approvalSessionRef.current, plannedIds);
    if (!started) return;
    approvalSessionRef.current = started;
    setApprovalSession(started);
    mutationLockRef.current = true;
    setWriteLocked(true);
    setMutationError(null);
    setMutationSuccess(null);
    try {
      const result = await api.approveTransactions(planId, plannedIds);
      const finished = finishApproval(approvalSessionRef.current, plannedIds);
      approvalSessionRef.current = finished;
      setApprovalSession(finished);
      setDeepLinkedTransaction((current) => plannedIds.includes(current.transaction?.id ?? "")
        ? applyDeepLinkedTransactionMutation(current, current.transaction!.id, "approved")
        : current);
      dispatchSelection({ kind: "none" });
      setMutationSuccess(approvedToast(result.approvedCount));
      // Approving the last new row leaves the approval list, which would
      // otherwise say nothing matches, and focus goes to that row.
      if (unapprovedOnly && !rows.some((txn) => !txn.approved && !plannedIds.includes(txn.id))) {
        setUnapprovedOnly(false);
        refocusRowIdRef.current = postedRowDomId(plannedIds[plannedIds.length - 1]!);
      }
      setBloomIds(plannedIds.map(postedRowDomId));
    } catch (cause) {
      // Only whole chunks are acknowledged. The failing chunk can still have
      // committed some rows before its response failed, so the count is an
      // uncertain remainder and never a clean zero. Refetch rather than guess.
      const acknowledged = cause instanceof BulkApprovalError ? cause.approvedCount : 0;
      const uncertain = Math.max(0, plannedIds.length - acknowledged);
      const failed = failApproval(approvalSessionRef.current, plannedIds, acknowledged);
      approvalSessionRef.current = failed;
      setApprovalSession(failed);
      const acknowledgedIds = plannedIds.slice(0, acknowledged);
      setDeepLinkedTransaction((current) => acknowledgedIds.includes(current.transaction?.id ?? "")
        ? applyDeepLinkedTransactionMutation(current, current.transaction!.id, "approved")
        : current);
      const detail = cause instanceof Error && cause.message ? ` (${cause.message})` : "";
      setMutationError(acknowledged > 0
        ? `${interruptedToast(acknowledged, uncertain)}${detail}`
        : `Approval did not complete. ${uncertain} transaction${uncertain === 1 ? "" : "s"} may or may not have been approved.${detail}`);
      refreshFirstPage();
      reload();
    } finally {
      mutationLockRef.current = false;
      setWriteLocked(false);
    }
  };

  const categoriseMany = (targets: readonly Transaction[], categoryId: string) =>
    categoriseItems(categorisableRows(targets).map((txn) => ({ id: txn.id, category_id: categoryId || null })));

  const flagMany = async (targets: readonly Transaction[], flagColor: string) => {
    const items = targets
      .filter((txn) => (txn.flag_color || "") !== flagColor)
      .map((txn) => ({ id: txn.id, flag_color: flagColor || null }));
    if (mutationLockRef.current || items.length === 0) return;
    const label = flagColor ? "Flagged" : "Removed the flag from";
    await runBulkWrite("flag", async () => {
      const summary = await api.flagTransactions(planId, items);
      if (bulkOutcomeIsComplete(summary)) {
        dispatchSelection({ kind: "none" });
        setMutationSuccess(bulkOutcomeToast(label, summary));
        return;
      }
      dispatchSelection({ kind: "only", ids: remainingWorkIds(summary) });
      setMutationError(bulkOutcomeToast(label, summary));
    });
  };

  const suggestCategories = async (targets: readonly Transaction[]) => {
    const rows = suggestionTargets(targets);
    if (suggesting || rows.length === 0) return;
    setSuggesting(true);
    setMutationError(null);
    setMutationSuccess(null);
    try {
      const suggestions = await api.suggestCategories(planId, suggestionRequestItems(rows));
      setSuggestionReview(reviewRows(rows, suggestions));
    } catch (cause) {
      setMutationError(cause instanceof Error ? cause.message : String(cause));
    } finally {
      setSuggesting(false);
    }
  };

  const applySuggestions = async (review: readonly SuggestionReviewRow[]) => {
    const items = appliedReviewItems(review);
    if (items.length === 0) return;
    const applied = await categoriseItems(items);
    if (applied) setSuggestionReview(null);
  };

  const categoriseItems = async (items: ReadonlyArray<{ id: string; category_id: string | null }>): Promise<boolean> => {
    if (mutationLockRef.current || items.length === 0) return false;
    let applied = false;
    await runBulkWrite("categorise", async () => {
      const summary = await api.categoriseTransactions(planId, items);
      if (bulkOutcomeIsComplete(summary)) {
        dispatchSelection({ kind: "none" });
        setMutationSuccess(bulkOutcomeToast("Categorised", summary));
        applied = true;
        return;
      }
      dispatchSelection({ kind: "only", ids: remainingWorkIds(summary) });
      setMutationError(bulkOutcomeToast("Categorised", summary));
    });
    return applied;
  };

  const setClearedMany = async (targets: readonly Transaction[], cleared: "cleared" | "uncleared") => {
    const applicable = clearedTargets(targets, cleared);
    if (mutationLockRef.current || clearedInFlightRef.current.size > 0 || applicable.length === 0) return;
    await runBulkWrite("cleared", async () => {
      try {
        const summary = await api.bulkClearedTransactions(
          planId,
          applicable.map((txn) => ({
            id: txn.id,
            expected_cleared: txn.cleared as "uncleared" | "cleared",
            cleared,
          })),
        );
        const label = cleared === "cleared" ? "Marked cleared" : "Marked uncleared";
        if (bulkOutcomeIsComplete(summary)) {
          dispatchSelection({ kind: "none" });
          setMutationSuccess(bulkOutcomeToast(label, summary));
        } else {
          dispatchSelection({ kind: "only", ids: remainingWorkIds(summary) });
          setMutationError(bulkOutcomeToast(label, summary));
        }
      } finally {
        // Even an uncertain write supersedes the previous toggle; the fresh
        // reads establish its result.
        setClearedOverlays((current) => supersedeClearedOverlays(current, new Set(applicable.map((txn) => txn.id))));
      }
    });
  };

  const deleteMany = async (targets: readonly Transaction[]) => {
    const live = targets.filter((txn) => !deletedIds.has(txn.id));
    if (live.length === 0) {
      setPendingBulkDeletion(null);
      return;
    }
    if (mutationLockRef.current) return;
    await runBulkWrite("delete", async () => {
      try {
        const summary = await api.bulkDeleteTransactions(
          planId,
          live.map((txn) => ({
            id: txn.id,
            ...(txn.approved ? {} : { expected_approved: false }),
          })),
        );
        const label = live.every((txn) => !txn.approved) ? "Rejected" : "Deleted";
        const followUp = bulkDeleteFollowUp(summary);
        if (followUp.complete) {
          dispatchSelection({ kind: "none" });
          setMutationSuccess(bulkOutcomeToast(label, summary));
        } else {
          dispatchSelection({ kind: "only", ids: followUp.retryIds });
          setMutationError(bulkOutcomeToast(label, summary));
        }
      } finally {
        // The dialog held pre-command snapshots; a row may have moved on the
        // server since, so any retry needs a fresh selection and confirmation.
        setPendingBulkDeletion(null);
      }
    });
  };

  // A category or report view totals only the split lines the report that
  // links to it counts, so the two agree.
  const totals = useMemo(
    () => flowTotals(narrowsLines ? footerRows.flatMap((txn) => reportLines(txn).filter(lineInView)) : footerRows),
    [categoryIds, filters.categoryIds.length, flow, narrowsLines, footerRows, wantsUncategorised],
  );
  // Escape clears a selection, as it closes the register's editors, once
  // nothing that takes the key first is open: an editor, a confirmation, a
  // dialog, a menu or the phone drawer. Focus stays in the register.
  const escapeClearsSelection = selectedRowIds.length > 0 && rowEdit.status === "idle" && compose.status !== "open"
    && !pendingDeletion && !pendingBulkDeletion && !pendingReconciledSave && !reconcileDraft && !suggestionReview
    && !cardSettingsOpen && !cardTermsOpen;
  useEffect(() => {
    if (!escapeClearsSelection) return;
    const onKeyDown = (event: KeyboardEvent) => {
      if (event.key !== "Escape" || event.defaultPrevented || mutationLockRef.current) return;
      if (document.querySelector('dialog[open], .mobile-nav-open, .filter-trigger[aria-expanded="true"], .account-icon-button[aria-expanded="true"], [role="combobox"][aria-expanded="true"]')) return;
      event.preventDefault();
      const active = document.activeElement;
      const keepsFocus = active instanceof HTMLElement && active !== document.body && !active.closest(".register-bulk-bar");
      dispatchSelection({ kind: "none" });
      if (!keepsFocus) selectAllFallback()?.focus({ preventScroll: true });
    };
    document.addEventListener("keydown", onKeyDown);
    return () => document.removeEventListener("keydown", onKeyDown);
  }, [escapeClearsSelection]);
  const selectedAnyReconciled = selectedRows.some((txn) => txn.cleared === "reconciled");
  const selectedAllReconciled = selectedRows.length > 0 && selectedRows.every((txn) => txn.cleared === "reconciled");
  const selectedTotals = useMemo(() => flowTotals(selectedRows), [selectedRows]);
  // Cards name their colours, and each row takes its own card's name. The
  // menu shows names only when every selected row is on the same card.
  const selectedFlagNames = useMemo(() => {
    const accounts = new Set(selectedRows.map((txn) => txn.account_id));
    const [only] = accounts;
    return accounts.size === 1 && only ? ledgerFlagNames(colourNamesByAccountId.get(only) ?? {}) : {};
  }, [selectedRows, colourNamesByAccountId]);

  const hasMoreToLoad = ((registerQuery && !queueMode) ? searchPage.hasMore : page.hasMore)
    && !page.filling
    && !queueMode;
  const footerMeta = registerQuery
    ? searchStatusCopy({
        shown: footerRows.length,
        scheduled: visibleSchedules.length,
        hasMore: searchPage.hasMore,
        loading: searchPage.loading,
        error: searchPage.error,
      })
    : `${footerRows.length} ${footerRows.length === 1 ? "transaction" : "transactions"} · ${formatMoney(totals.inflow)} in · ${formatMoney(totals.outflow)} out · ${formatMoney(totals.net, { sign: true })} net`;
  const settledRegister = !registerQuery && !queueMode && page.loaded && !page.filling && !page.loadingMore && !page.error;
  const olderWalkStalled = settledRegister && hasMoreToLoad
    && olderTap?.viewKey === olderTapViewKey
    && olderTap.rowCount === rows.length
    && olderTap.loads >= OLDER_LOADS_PER_WALK;
  const searchedBackTo = page.transactions.at(-1)?.date;
  const earliestListed = footerRows.at(-1)?.date;
  const olderTapNote = !settledRegister
    ? null
    : !page.hasMore
      ? (footerRows.length > 0 && earliestListed ? `No older transactions. Earliest here: ${formatDate(earliestListed)}.` : null)
      : olderWalkStalled && searchedBackTo
        ? `Nothing older in this view back to ${formatDate(searchedBackTo)}.`
        : null;
  const footerMetaWithMore = filters.accountIds.length > 1 && hasMoreToLoad && !olderTapNote
    ? `${footerMeta} · Load older transactions to extend this multi-account result.`
    : footerMeta;

  // The footer loads older rows as it nears the viewport, and again while it
  // stays there, so the reader never taps through pages this view lists
  // nothing from. Search keeps its button: its pages are already matches.
  const autoLoadOlder = footerInView && settledRegister && hasMoreToLoad && !olderWalkStalled;
  useEffect(() => {
    if (autoLoadOlder) {
      void loadOlder();
    }
  }, [autoLoadOlder, rows.length, page.nextOffset]);
  const searchFurtherBack = () => {
    void loadOlder({ freshWalk: true });
  };

  const mutationBusy = writeLocked || Boolean(mutatingId);
  const deepLinkError = planSelectionError
    ?? (deepLink.kind === "invalid" ? deepLink.message : deepLinkedTransaction.error);
  const registerLoaded = page.loaded || Boolean(forcedTransaction);
  const orderedGroups = useMemo(() => splitCategoryGroups(categoryGroups), [categoryGroups]);
  const rowSurface: RowEditSurface = {
    session: rowEdit,
    context: { writeLocked, mutatingId },
    payees: payees.data ?? NO_PAYEES,
    accounts,
    accountColumn: !selectedAccount,
    groups: orderedGroups,
    begin: (action) => {
      setCompose((current) => (
        current.status === "open" && !current.saving
          ? reduceCompose(current, { type: "close" })
          : current
      ));
      dispatchRowEdit(action);
    },
    dispatch: dispatchRowEdit,
    commit: (options) => {
      void commitRowEdit(options);
    },
    cancel: () => dispatchRowEdit({ type: "cancel" }),
  };
  // Every row but the one being edited gets this surface. It changes only with
  // what an idle row reads, so a keystroke in the open row, or a late request
  // landing, re-renders that row alone instead of the whole register.
  const rowSurfaceRef = useRef(rowSurface);
  rowSurfaceRef.current = rowSurface;
  const idleRowSurface = useMemo<RowEditSurface>(() => ({
    session: IDLE_ROW_EDIT,
    context: { writeLocked, mutatingId },
    payees: rowSurface.payees,
    accounts,
    accountColumn: !selectedAccount,
    groups: orderedGroups,
    begin: (action) => rowSurfaceRef.current.begin(action),
    dispatch: (action) => rowSurfaceRef.current.dispatch(action),
    commit: (options) => rowSurfaceRef.current.commit(options),
    cancel: () => rowSurfaceRef.current.cancel(),
  }), [accounts, mutatingId, orderedGroups, rowSurface.payees, selectedAccount, writeLocked]);
  const flagNamesByAccountId = useMemo(
    () => new Map(accounts.map((account) => [account.id, ledgerFlagNames(colourNamesByAccountId.get(account.id) ?? {})])),
    [accounts, colourNamesByAccountId],
  );
  const rowActionsRef = useRef<PostedRowActions>(null!);
  rowActionsRef.current = {
    select: (id, extend) => {
      const index = selectionRows.findIndex((row) => row.id === id);
      if (index >= 0) dispatchSelection({ kind: extend ? "extend" : "toggle", index });
    },
    remove: (txn) => {
      rowSurface.cancel();
      setPendingDeletion(txn);
      setMutationError(null);
    },
    duplicate: (txn) => duplicateFor(txn)?.(),
    toggleCleared: (txn) => void toggleCleared(txn),
    approve: (id) => void approveMany([id]),
    confirm: (txn) => void confirmAmount(txn),
  };
  // Only the rows near the viewport are in the DOM on long lists; the rest
  // are spacer rows of the same height.
  const [focusedRowId, setFocusedRowId] = useState<string | null>(null);
  const windowItems = useMemo(
    () => rows.map((txn) => ({ id: txn.id, lines: 1 + (txn.id === splitEditorId ? 0 : txn.subtransactions?.length ?? 0) })),
    [rows, splitEditorId],
  );
  const windowPinned = useMemo(
    () => [editingRowId, deepLinkedTransactionId, focusedRowId].filter((id): id is string => id !== null),
    [deepLinkedTransactionId, editingRowId, focusedRowId],
  );
  const registerWindow = useRegisterWindow({
    items: windowItems,
    pinned: windowPinned,
    measure: (id) => {
      const posted = document.getElementById(registerRowDomId({ kind: "posted", transaction: { id } as Transaction }));
      if (!posted) return null;
      let height = posted.getBoundingClientRect().height;
      // Split lines follow their parent row directly.
      for (let next = posted.nextElementSibling; next?.id.startsWith(`${posted.id}-`); next = next.nextElementSibling) {
        height += next.getBoundingClientRect().height;
      }
      return height;
    },
  });
  const lockedComposeAccount = selectedAccount && !selectedAccount.closed ? selectedAccount : null;
  const composeAccounts = useMemo(
    () => visibleAccounts.filter((account) => !account.closed),
    [visibleAccounts],
  );
  const canCompose = Boolean(lockedComposeAccount || composeAccounts.length);
  // A new ledger has nothing to filter, so it needs a way forward rather
  // than advice about date ranges and search terms.
  const noAccounts = accounts.length === 0;
  const noOpenAccounts = !accounts.some((account) => !account.closed);
  const emptyLedger = page.loaded && page.transactions.length === 0 && !filters.from && !filters.to;
  const emptyMessage = noOpenAccounts && emptyLedger
      ? "All your accounts are closed"
      : page.loaded && page.transactions.length === 0
      ? filters.from || filters.to ? "No transactions in this date range." : "No transactions yet."
      : deferredSearch.trim()
        ? "No transactions match this search."
        : "No transactions match these filters.";
  const emptyDetail = noOpenAccounts && emptyLedger
      ? <>New transactions need an open account. <Link to="/accounts/new">Create one</Link> to keep recording.</>
      : emptyLedger && !deferredSearch.trim() && canCompose
        ? "Choose + Add transaction to record the first one."
        : emptyLedger && !deferredSearch.trim() && selectedAccount?.closed
          ? "Closed: kept under Closed with all its transactions. Reopen it to record new ones."
          : "Try widening the date range, clearing filters, or shortening the search term.";
  const reconciliationBusy = mutationBusy;
  const reviewedStatementBalance = reconcileDraft ? statementBalanceOf(reconcileDraft) : null;
  const reconciliationPreviewData = reconciliationPreview.data
    && reconcileDraft
    && reconciliationPreview.data.account.id === reconcileDraft.accountId
    && reconciliationPreview.data.statement_date === reconcileDraft.statementDate
    ? reconciliationPreview.data
    : null;
  const reconciliationDifference = reconciliationPreviewData && reviewedStatementBalance !== null
    ? reviewedStatementBalance - reconciliationPreviewData.projected_reconciled_balance
    : null;
  const reconciliationCanConfirm = Boolean(
    reconcileDraft?.reviewReady
      && reconcileDraft.confirmationChecked
      && reconciliationPreviewData
      && !reconciliationPreview.loading
      && !reconciliationPreview.error
      && reconciliationDifference === 0,
  );

  // A new ledger has nothing to filter, search, total or reconcile, so it
  // shows only the one step that leads anywhere.
  if (noAccounts) {
    return (
      <>
        <div className="report-header register-header">
          <div><h1 ref={setHeading} tabIndex={-1}>{registerLabel}</h1></div>
        </div>
        <StatusPanel title="Start with an account">
          Transactions live in accounts. Add the one you spend from most, with today’s balance.
        </StatusPanel>
        <div className="register-toolbar-actions register-first-account">
          <Link to="/accounts/new" className="register-add-link">+ Add your first account</Link>
        </div>
      </>
    );
  }

  return (
    <>
      {(() => {
        // The account's own actions sit beside its name, which leaves the filter bar one line for the rows.
        const title = (
          <div className="register-title-row">
            <h1 ref={setHeading} tabIndex={-1}>{registerLabel}</h1>
            <button
              type="button"
              className="register-header-action"
              onClick={openReconcile}
              disabled={Boolean(mutatingId)}
            >
              Reconcile
            </button>
            {selectedAccount && (
              <button
                type="button"
                ref={cardSettingsButtonRef}
                className="register-header-action"
                aria-expanded={cardSettingsOpen}
                aria-controls="account-settings"
                disabled={cardSettingsSaving}
                onClick={() => setCardSettingsAccountId(cardSettingsOpen ? null : selectedAccount.id)}
              >
                Account settings <span aria-hidden="true">{cardSettingsOpen ? "▴" : "▾"}</span>
              </button>
            )}
          </div>
        );
        const balanceRow = (
          <div className="headline-row register-balances">
            <div className="headline-figure register-balance-hero">
              <span className="figure-label">Balance</span>
              <span key={balances.today} className={`figure-value figure-settle ${balanceTone(balances.today)}`}>
                {formatMoney(balances.today)}
              </span>
              <span className="register-balance-detail">
                {balances.today !== balances.working && (
                  <span className="register-balance-note">Working {formatMoney(balances.working)} including posted scheduled</span>
                )}
                <span className="register-balance-breakdown">
                  {formatMoney(balances.cleared)} cleared · <span className={balanceTone(balances.uncleared)}>{formatMoney(balances.uncleared)}</span> uncleared
                </span>
                {selectedAccount?.last_reconciled_date && (
                  <span className="register-balance-note">Last reconciled {formatDate(selectedAccount.last_reconciled_date)}</span>
                )}
              </span>
            </div>
          </div>
        );
        return (masthead || mastheadPending) && selectedAccount
          ? <RegisterMasthead key={`${planId}|${selectedAccount.id}`} scene={masthead} accountName={selectedAccount.name}>{title}{balanceRow}</RegisterMasthead>
          : (
            <div className="report-header register-header">
              <div>{title}</div>
              {balanceRow}
            </div>
          );
      })()}
      <FilterRail
        filters={filters}
        setFilters={setFilters}
        busy={page.loading || page.filling || page.loadingMore}
        collapsible
        accountScopeFixed={Boolean(selectedAccount)}
        // A report drill-down hides rows no filter control accounts for.
        scopeNote={flow === "activity" ? "Uncategorised transfers not shown" : flow === "outflow" || wantsUncategorised ? "Outflows only" : undefined}
      >
        {/* The follow-up chips narrow the rows too, so they share the filter bar's line with Search and Add. */}
        <div className="register-follow-ups">
          {showsUnapprovedBadge(unapprovedCount, unapprovedOnly, Boolean(unapprovedCountQuery.error)) && (
            <button
              type="button"
              className={unapprovedOnly ? "approval-pill approval-pill-active" : "approval-pill"}
              onClick={() => setUnapprovedOnly((current) => !current)}
            >
              {unapprovedOnly
                ? "Showing new transactions · clear"
                : unapprovedBadgeLabel(unapprovedCount, Boolean(unapprovedCountQuery.error))}
            </button>
          )}
          {unapprovedOnly && eligibleIds.length > 0 && (
            <button
              type="button"
              className="approval-pill"
              onClick={() => void approveMany(eligibleIds)}
              disabled={writeLocked || eligibleIds.some((id) => approvalSession.pending.has(id))}
            >
              {eligibleIds.some((id) => approvalSession.pending.has(id))
                ? "Approving…"
                : approveAllLabel(eligibleIds.length)}
            </button>
          )}
          {(toConfirmCount > 0 || toConfirmOnly) && (
            <button
              type="button"
              className={toConfirmOnly ? "confirm-pill confirm-pill-active" : "confirm-pill"}
              onClick={() => toggleFollowUpOnly("needs_confirmation")}
              aria-pressed={toConfirmOnly}
            >
              <span className="confirm-pill-glyph" aria-hidden="true">≈</span>
              {toConfirmOnly ? "Showing to confirm · clear" : `${toConfirmCount} to confirm`}
            </button>
          )}
          {(toClaimCount > 0 || toClaimOnly) && (
            <button
              type="button"
              className={toClaimOnly ? "claim-pill claim-pill-active" : "claim-pill"}
              onClick={() => toggleFollowUpOnly("to_claim")}
              aria-pressed={toClaimOnly}
            >
              <ClaimGlyph />
              {toClaimOnly ? "Showing to claim · clear" : `${toClaimCount} to claim`}
            </button>
          )}
          {uncategorisedCount > 0 && !wantsUncategorised && (
            <button
              type="button"
              className="uncat-pill"
              onClick={() => setFilters({ categoryIds: [UNCATEGORISED_CATEGORY_ID] })}
            >
              {uncategorisedCount} uncategorised
            </button>
          )}
          {wantsUncategorised && (
            <button type="button" className="uncat-pill uncat-pill-active" onClick={() => setFilters({ categoryIds: [] })}>
              Showing uncategorised · clear
            </button>
          )}
        </div>
        <div className="search-stack">
          <input
            type="search"
            name="search"
            className="search-input"
            placeholder="Search"
            title="Search payee, memo, category or amount"
            value={search}
            // Set at once, as a controlled input must be: a transition can drop the keystroke that empties
            // the box. deferredSearch already keeps the list's work off the typing.
            onChange={(event) => setSearch(event.target.value)}
            aria-label="Search transactions"
          />
        </div>
        <button
          type="button"
          ref={addTransactionRef}
          className="register-add-link"
          onClick={openCompose}
          disabled={!canCompose || mutationBusy}
          title={!canCompose
            ? selectedAccount?.closed ? "This account is closed"
              : noOpenAccounts ? "All accounts are closed. Add an open account first."
              : undefined
            : undefined}
        >
          + Add transaction
        </button>
      </FilterRail>
      {cardTermsOpen && selectedAccount && (
        <CardTermsDialog
          accountId={selectedAccount.id}
          onClose={() => setCardTermsOpen(false)}
          onSaved={(message) => { setMutationError(null); setMutationSuccess(message); setCardTermsGeneration((n) => n + 1); }}
        />
      )}

      {selectedRowIds.length > 0 && (
        <div className="register-bulk-bar" role="group" aria-label="Selected transaction actions">
          <button type="button" className="register-bulk-action register-bulk-clear" onClick={() => {
            // The bar goes with the selection; keep keyboard focus on the
            // register's select-all box rather than letting it fall to <body>.
            document.querySelector<HTMLInputElement>("input[aria-label='Select all visible transactions']")?.focus();
            dispatchSelection({ kind: "none" });
          }} disabled={mutationBusy} aria-label="Clear selection">
            × {selectedRowIds.length} selected
          </button>
          <span className="register-bulk-total" role="status">
            Total <strong>{formatMoney(selectedTotals.net, { sign: true })}</strong>
            {selectedTotals.inflow > 0 && selectedTotals.outflow > 0 && (
              <span className="register-bulk-total-split">{formatMoney(selectedTotals.inflow)} in · {formatMoney(selectedTotals.outflow)} out</span>
            )}
          </span>
          <span className="register-bulk-sep" aria-hidden="true" />
          {selectedUnapprovedIds.length > 0 && (
            <button
              type="button"
              className="register-bulk-action register-bulk-approve"
              onClick={() => void approveMany(selectedUnapprovedIds)}
              disabled={writeLocked || selectedUnapprovedIds.some((id) => approvalSession.pending.has(id))}
            >
              {selectedUnapprovedIds.some((id) => approvalSession.pending.has(id)) ? "Approving…" : `Approve ${selectedUnapprovedIds.length}`}
            </button>
          )}
          <button type="button" className="register-bulk-action register-bulk-delete" onClick={() => { setPendingBulkDeletion(selectedRows); setMutationError(null); }} disabled={mutationBusy}>
            {selectedRows.every((txn) => !txn.approved) ? "Reject" : "Delete"}
          </button>
          <span className="register-bulk-sep" aria-hidden="true" />
          <CategorySelect
            aria-label="Set category for selected transactions"
            value=""
            onChange={(categoryId) => { if (categoryId) void categoriseMany(selectedRows, categoryId); }}
            groups={orderedGroups}
            emptyLabel="Categorise…"
            disabled={mutationBusy}
          />
          <select
            aria-label="Set flag for selected transactions"
            value=""
            onChange={(event) => { if (event.target.value) void flagMany(selectedRows, event.target.value === NO_FLAG ? "" : event.target.value); }}
            disabled={mutationBusy}
          >
            <option value="">Flag…</option>
            {FLAG_COLOURS.map((colour) => {
              const name = selectedFlagNames[colour];
              return <option key={colour} value={colour}>{name ? `${name} (${flagTitle(colour)})` : flagTitle(colour)}</option>;
            })}
            <option value={NO_FLAG}>Remove flag</option>
          </select>
          {categoriserEnabled && (
            <button
              type="button"
              ref={suggestButtonRef}
              className="register-bulk-action"
              onClick={() => void suggestCategories(selectedRows)}
              disabled={mutationBusy || suggesting || suggestionTargets(selectedRows).length === 0}
              title="Send the selected transactions to TypeSafe's Jev model for a suggested category each. You review before anything changes."
            >
              {suggesting ? "Suggesting…" : "Suggest categories"}
            </button>
          )}
          <span className="register-bulk-sep" aria-hidden="true" />
          {/* As on iOS: reconciled rows keep their status, and say so. */}
          <button type="button" className="register-bulk-action" onClick={() => void setClearedMany(selectedRows, "cleared")} disabled={mutationBusy || selectedAllReconciled} aria-describedby={selectedAnyReconciled ? "register-bulk-locked" : undefined}>Mark cleared</button>
          <button type="button" className="register-bulk-action" onClick={() => void setClearedMany(selectedRows, "uncleared")} disabled={mutationBusy || selectedAllReconciled} aria-describedby={selectedAnyReconciled ? "register-bulk-locked" : undefined}>Mark uncleared</button>
          {selectedAnyReconciled && <span id="register-bulk-locked" className="register-bulk-note">Reconciled transactions stay locked</span>}
        </div>
      )}
      {page.error && (
        <StatusPanel error title={<>Could not load {page.loaded ? "older " : ""}transactions.</>}>
          {page.error}
        </StatusPanel>
      )}
      {deepLinkError && (
        <StatusPanel error className="compact-panel" role="alert" title="Could not open this transaction link.">
          {deepLinkError}
        </StatusPanel>
      )}
      {deepLinkedTransaction.loading && (
        <StatusPanel className="compact-panel" role="status" title="Opening linked transaction…" />
      )}
      {unapprovedCountQuery.error && !unapprovedOnly && (
        <StatusPanel error role="alert" title="Could not count transactions awaiting approval.">
          {unapprovedCountQuery.error} Open “New to approve” to load them anyway.
        </StatusPanel>
      )}
      {approvalQueue.error && (
        <StatusPanel error role="alert" title="Could not load transactions awaiting approval.">
          {approvalQueue.error}
        </StatusPanel>
      )}
      {mutationError && (
        <StatusPanel error className="compact-panel" role="alert" title={reconcileDraft ? "Could not prepare this reconciliation." : "Could not update this transaction."}>
          {mutationError}
        </StatusPanel>
      )}
      {mutationSuccess && (
        <div className="status-panel status-panel-success compact-panel register-toast" role="status">
          <p className="status-title">{mutationSuccess}</p>
          <button type="button" className="register-toast-dismiss" aria-label="Dismiss" onClick={() => {
            // The toast goes with its message; keep focus in the register.
            addTransactionRef.current?.focus();
            setMutationSuccess(null);
          }}>×</button>
        </div>
      )}
      {reconcileDraft && (
        <section
          className="transaction-editor reconcile-editor"
          aria-labelledby="reconcile-account-heading"
          onKeyDown={(event) => {
            if (event.key !== "Escape" || reconciliationBusy) return;
            event.preventDefault();
            setReconcileDraft(null);
            setMutationError(null);
          }}
        >
          <div className="section-heading">
            <div>
              <span className="section-title" id="reconcile-account-heading">Reconcile account</span>
              <span className="section-meta">
                Choose the account, statement date, and exact statement balance before you confirm the reconciliation.
              </span>
            </div>
            <button
              type="button"
              className="text-button"
              onClick={() => {
                setReconcileDraft(null);
                setMutationError(null);
              }}
              disabled={reconciliationBusy}
            >
              Cancel
            </button>
          </div>
          <form
            className="transaction-editor-form"
            noValidate
            onSubmit={(event) => {
              // Enter does what the editor's main button does.
              event.preventDefault();
              if (reconciliationBusy) return;
              if (!reconcileDraft.reviewReady) reviewReconciliation();
              else if (reconciliationCanConfirm) void submitReconciliation();
            }}
          >
            <div className="field-row reconcile-grid">
              <label className="field">
                <span className="field-label">Account</span>
                <select
                  ref={reconcileFirstFieldRef}
                  value={reconcileDraft.accountId}
                  onChange={(event) => updateReconcile({
                    accountId: event.target.value,
                    statementBelowZero: (accounts.find((account) => account.id === event.target.value)?.cleared_balance ?? 0) < 0,
                  })}
                  disabled={reconciliationBusy}
                  required
                >
                  <option value="">Choose account</option>
                  {accounts.map((account) => (
                    <option key={account.id} value={account.id}>
                      {account.name}
                      {account.closed ? " (closed)" : ""}
                    </option>
                  ))}
                </select>
              </label>
              <label className="field">
                <span className="field-label">Statement date</span>
                <input
                  type="date"
                  value={reconcileDraft.statementDate}
                  onChange={(event) => updateReconcile({ statementDate: event.target.value })}
                  disabled={reconciliationBusy}
                  required
                />
              </label>
              <div className="signed-balance">
                <label className="field">
                  <span className="field-label">Statement balance</span>
                  <input
                    type="text"
                    inputMode="decimal"
                    placeholder={amountPlaceholder()}
                    value={reconcileDraft.statementBalance}
                    onChange={(event) => {
                      const typed = splitTypedSign(event.target.value);
                      updateReconcile({
                        statementBalance: typed.rest,
                        ...(typed.negative !== null ? { statementBelowZero: typed.negative } : {}),
                      });
                    }}
                    aria-describedby="reconcile-balance-note"
                    disabled={reconciliationBusy}
                    required
                  />
                </label>
                <label className="transaction-editor-checkbox">
                  <input
                    type="checkbox"
                    checked={reconcileDraft.statementBelowZero}
                    onChange={(event) => updateReconcile({ statementBelowZero: event.target.checked })}
                    disabled={reconciliationBusy}
                  />
                  Below zero
                </label>
                <span id="reconcile-balance-note" className="field-note">Enter the exact balance shown on the statement.</span>
              </div>
            </div>

            <p className="diagnostic-note">
              Every cleared transaction dated on or before {reconcileDraft.statementDate ? formatDate(reconcileDraft.statementDate) : "the statement date"} becomes reconciled.
              Uncleared transactions and later cleared transactions stay unchanged.
            </p>

            {reconcileDraft.reviewReady && (
              <div className="reconcile-review" aria-live="polite" ref={reconcileReviewRef} tabIndex={-1}>
                {reconciliationPreview.loading ? (
                  <p className="diagnostic-note">Loading the latest reconciliation preview…</p>
                ) : reconciliationPreview.error ? (
                  <StatusPanel error className="compact-panel" role="alert" title="Could not load the reconciliation preview.">
                    {reconciliationPreview.error}
                  </StatusPanel>
                ) : reconciliationPreviewData && reviewedStatementBalance !== null ? (
                  <>
                    <div className="reconcile-review-grid">
                      <ReviewFigure label="Account" value={reconciliationPreviewData.account.name} />
                      <ReviewFigure label="Statement date" value={formatDate(reconciliationPreviewData.statement_date)} />
                      <ReviewFigure label="Current reconciled balance" value={formatMoney(reconciliationPreviewData.current_reconciled_balance, { sign: reconciliationPreviewData.current_reconciled_balance > 0 })} />
                      <ReviewFigure label="Projected reconciled balance" value={formatMoney(reconciliationPreviewData.projected_reconciled_balance, { sign: reconciliationPreviewData.projected_reconciled_balance > 0 })} />
                      <ReviewFigure label="Cleared candidates" value={String(reconciliationPreviewData.candidate_transaction_count)} />
                      <ReviewFigure label="Statement balance" value={formatMoney(reviewedStatementBalance, { sign: reviewedStatementBalance > 0 })} />
                      <ReviewFigure label="Difference" value={formatMoney(reconciliationDifference ?? 0, { sign: true })} tone={reconciliationDifference === 0 ? undefined : "negative"} />
                    </div>
                    {reconciliationDifference !== 0 && (
                      <p className="diagnostic-note">The statement balance must match the projected reconciled balance before this can be confirmed.</p>
                    )}
                    <label className="transaction-editor-checkbox reconcile-confirmation">
                      <input
                        type="checkbox"
                        checked={reconcileDraft.confirmationChecked}
                        onChange={(event) => setReconcileDraft((current) => current ? { ...current, confirmationChecked: event.target.checked } : current)}
                        disabled={reconciliationBusy || reconciliationDifference !== 0}
                      />
                      I understand that cleared transactions through this date will be locked in as reconciled.
                    </label>
                  </>
                ) : null}
              </div>
            )}

            {reconcileDraft.mismatch && (
              <div className="status-panel status-panel-error reconcile-mismatch" role="alert">
                <p className="status-title">The statement balance does not match the reconciled total.</p>
                <p className="status-detail">
                  Update the cleared transactions on or before {formatDate(reconcileDraft.statementDate)} or correct the statement balance, then try again.
                </p>
                <div className="reconcile-review-grid reconcile-review-grid-mismatch">
                  <ReviewFigure label="Already reconciled" value={formatMoney(reconcileDraft.mismatch.current_reconciled_balance)} />
                  <ReviewFigure label="Projected after this reconciliation" value={formatMoney(reconcileDraft.mismatch.projected_reconciled_balance, { sign: reconcileDraft.mismatch.projected_reconciled_balance > 0 })} />
                  <ReviewFigure label="Statement balance" value={formatMoney(reconcileDraft.mismatch.statement_balance, { sign: reconcileDraft.mismatch.statement_balance > 0 })} />
                  <ReviewFigure label="Off by" value={formatMoney(reconcileDraft.mismatch.difference, { sign: true })} tone={reconcileDraft.mismatch.difference === 0 ? undefined : "negative"} />
                </div>
              </div>
            )}

            <div className="transaction-editor-actions">
              <button
                type="button"
                className="text-button"
                onClick={() => {
                  setReconcileDraft(null);
                  setMutationError(null);
                }}
                disabled={reconciliationBusy}
              >
                Cancel
              </button>
              {!reconcileDraft.reviewReady ? (
                <button type="submit" className="save-button" disabled={reconciliationBusy}>
                  Review reconciliation
                </button>
              ) : (
                <button
                  type="submit"
                  className="save-button"
                  disabled={reconciliationBusy || !reconciliationCanConfirm}
                >
                  {reconciliationBusy ? "Reconciling…" : "Confirm reconciliation"}
                </button>
              )}
            </div>
          </form>
        </section>
      )}
      {pendingDeletion && (
        <section
          className="transaction-delete-confirm"
          role="region"
          aria-labelledby="delete-transaction-heading"
          onKeyDown={(event) => {
            if (event.key !== "Escape" || writeLocked || mutatingId === pendingDeletion.id) return;
            event.preventDefault();
            setPendingDeletion(null);
          }}
        >
          <div>
            <h2 id="delete-transaction-heading">{pendingDeletion.approved ? "Delete transaction?" : "Reject new transaction?"}</h2>
            <p id="delete-transaction-detail">
              {pendingDeletion.payee_name ?? (pendingDeletion.transfer_account_id ? "This transfer" : "This transaction")} will be deleted.
              {pendingDeletion.parent_transaction_id
                ? " The split line on the other account stays and loses this transfer link."
                : pendingDeletion.transfer_transaction_id
                  ? " Its linked transfer entry will also be removed."
                  : ""}
            </p>
          </div>
          <div className="transaction-delete-confirm-actions">
            <button type="button" ref={deleteCancelRef} className="text-button" onClick={() => setPendingDeletion(null)} disabled={writeLocked || mutatingId === pendingDeletion.id}>Cancel</button>
            <button type="button" className="transaction-delete-button" onClick={() => void deleteTransaction(pendingDeletion)} disabled={writeLocked || mutatingId === pendingDeletion.id}>
              {mutatingId === pendingDeletion.id ? "Removing…" : pendingDeletion.approved ? "Delete transaction" : "Reject transaction"}
            </button>
          </div>
        </section>
      )}
      {pendingReconciledSave && rowEdit.status !== "idle" && (
        <section
          className="transaction-delete-confirm"
          role="region"
          aria-labelledby="reconciled-save-heading"
          onKeyDown={(event) => {
            if (event.key !== "Escape" || writeLocked) return;
            event.preventDefault();
            cancelReconciledSave();
          }}
        >
          <div>
            <h2 id="reconciled-save-heading">Save transaction changes?</h2>
            <p>This transaction or a linked transfer has been reconciled. Its status stays locked, but changing its amount, account, date, or transfer destination can make your next reconciliation inaccurate.</p>
          </div>
          <div className="transaction-delete-confirm-actions">
            <button type="button" ref={reconciledSaveCancelRef} className="text-button" onClick={cancelReconciledSave} disabled={writeLocked}>Cancel</button>
            <button
              type="button"
              className="register-compose-save"
              onClick={() => void commitRowEdit({ ...pendingReconciledSave, reconciledConfirmed: true })}
              disabled={writeLocked}
            >
              Save changes
            </button>
          </div>
        </section>
      )}
      {suggestionReview && (
        <CategorySuggestionReview
          rows={suggestionReview}
          groups={orderedGroups}
          busy={mutationBusy}
          onChange={setSuggestionReview}
          onApply={() => void applySuggestions(suggestionReview)}
          onCancel={() => setSuggestionReview(null)}
          headingRef={suggestionHeadingRef}
        />
      )}
      {pendingBulkDeletion && (
        <section
          className="transaction-delete-confirm"
          role="region"
          aria-labelledby="delete-many-heading"
          onKeyDown={(event) => {
            if (event.key !== "Escape" || mutationBusy) return;
            event.preventDefault();
            setPendingBulkDeletion(null);
          }}
        >
          <div>
            <h2 id="delete-many-heading">
              {pendingBulkDeletion.every((txn) => !txn.approved)
                ? `Reject ${pendingBulkDeletion.length} new transaction${pendingBulkDeletion.length === 1 ? "" : "s"}?`
                : `Delete ${pendingBulkDeletion.length} transaction${pendingBulkDeletion.length === 1 ? "" : "s"}?`}
            </h2>
            <p>Linked transfer entries are removed with them. Split lines on other accounts stay and lose their transfer link.</p>
          </div>
          <div className="transaction-delete-confirm-actions">
            <button type="button" ref={bulkDeleteCancelRef} className="text-button" onClick={() => setPendingBulkDeletion(null)} disabled={mutationBusy}>Cancel</button>
            <button type="button" className="transaction-delete-button" onClick={() => void deleteMany(pendingBulkDeletion)} disabled={mutationBusy}>
              {mutationBusy ? "Removing…" : pendingBulkDeletion.every((txn) => !txn.approved) ? "Reject transactions" : "Delete transactions"}
            </button>
          </div>
        </section>
      )}
      {page.loading && !page.loaded && (
        <StatusPanel title="Loading transactions…" />
      )}
      {/* The queue is fetched only when this flow opens, so it needs its own
          waiting state -- the register itself is already up by then. */}
      {unapprovedOnly && approvalQueue.data === null && approvalQueue.loading && !approvalQueue.error && (
        <StatusPanel title="Loading transactions awaiting approval…" />
      )}
      {toConfirmOnly && confirmationRows === null && !confirmationQueue.error && (
        <StatusPanel title="Loading transactions to confirm…" />
      )}
      {toConfirmOnly && confirmationQueue.error && (
        <StatusPanel title="Could not load transactions to confirm." error>{confirmationQueue.error}</StatusPanel>
      )}
      {toClaimOnly && claimRows === null && !claimQueue.error && (
        <StatusPanel title="Loading transactions to claim…" />
      )}
      {toClaimOnly && claimQueue.error && (
        <StatusPanel title="Could not load transactions to claim." error>{claimQueue.error}</StatusPanel>
      )}

      {/* Account settings stay open while a save refetches the register. */}
      {(registerLoaded || cardSettingsOpen) && (
        <section className="report-section">
          {selectedAccount && cardSettingsOpen && <AccountSettings
            key={`${planId}:${selectedAccount.id}:${selectedRewardCard?.id ?? "none"}`}
            planId={planId}
            account={selectedAccount}
            card={selectedRewardCard}
            termsGeneration={cardTermsGeneration}
            onEditTerms={() => setCardTermsOpen(true)}
            firstFieldRef={cardSettingsFirstFieldRef}
            onSavingChange={setCardSettingsSaving}
            onClose={() => setCardSettingsAccountId(null)}
            onDeleted={(message) => {
              setCardSettingsAccountId(null);
              setMutationError(null);
              setMutationSuccess(message);
              toastFollowsScopeRef.current = true;
              navigate("/transactions?range=all&accounts=all", { replace: true });
            }}
            onSaved={(message, card) => {
              if (card) setSavedRewardCards((previous) => ({ planId, cards: { ...(previous.planId === planId ? previous.cards : {}), [card.id]: card } }));
              setMutationError(null);
              setMutationSuccess(message);
              refreshFirstPage();
              reload();
            }}
          />}
          {registerLoaded && (
            <>
            {rows.length > 0 || showScheduledDisclosure || compose.status === "open" ? (
              <div className="table-wrap table-wrap-wide">
                <table className={selectedAccount ? "ledger-table register-table register-table-one-account" : "ledger-table register-table"}>
                  <thead>
                    <tr>
                      <th className="register-select-heading">
                        <input
                          type="checkbox"
                          ref={(node) => {
                            if (node) node.indeterminate = selectionHeader === "some";
                          }}
                          checked={selectionHeader === "all"}
                          onChange={() => dispatchSelection({
                            kind: selectionHeader === "all" ? "none" : "all",
                          })}
                          disabled={mutationBusy || selectionRows.length === 0}
                          aria-label="Select all visible transactions"
                        />
                      </th>
                      <th>Date</th>
                      <th>Account</th>
                      <th title="Who you paid, or who paid you">Payee</th>
                      <th>Category</th>
                      <th>Memo</th>
                      <th className="num" title="Money out: what you spent or paid">Outflow</th>
                      <th className="num" title="Money in: what you received">Inflow</th>
                      <th className="register-status-heading">Cleared</th>
                    </tr>
                  </thead>
                  <tbody onFocusCapture={(event) => {
                    const id = registerRowIdFromDom(event.target, rows);
                    if (id) setFocusedRowId(id);
                  }}>
                    {compose.status === "open" && (
                      <RegisterComposeRow
                        state={compose}
                        accounts={composeAccounts}
                        transferAccounts={accounts}
                        lockedAccount={lockedComposeAccount}
                        payees={payees.data ?? []}
                        categoryGroups={categoryGroups}
                        disabled={mutationBusy && mutatingId !== "compose"}
                        focusNonce={composeFocus}
                        flagNames={ledgerFlagNames(colourNamesByAccountId.get(compose.draft.accountId) ?? {})}
                        onChange={setCompose}
                        onCancel={() => {
                          setCompose(closedCompose());
                          setMutationError(null);
                        }}
                        onSave={(keepOpen) => void saveCompose(keepOpen)}
                      />
                    )}
                    {showScheduledDisclosure && (
                      <RegisterScheduledDisclosure
                        key={selectedAccountId ?? "all"}
                        schedules={visibleSchedules}
                        posted={postedFutureRows}
                        loading={schedules.loading}
                        error={schedules.error}
                        accounts={accounts}
                        categoryGroups={categoryGroups}
                        payees={payees.data ?? []}
                        renderPosted={(txn) => [
                          <RegisterEditableRow
                            key={txn.id}
                            row={{ kind: "posted", transaction: txn }}
                            surface={rowSurface}
                            leading={null}
                            account={txn.account_name}
                            onDelete={() => {
                              rowSurface.cancel();
                              setPendingDeletion(txn);
                              setMutationError(null);
                            }}
                            onDuplicate={duplicateFor(txn)}
                            status={(
                              <ClearedStatus
                                transaction={txn}
                                busy={writeLocked || mutatingId === txn.id}
                                onToggle={() => void toggleCleared(txn)}
                                onApprove={() => void approveMany([txn.id])}
                                approving={approvalSession.pending.has(txn.id)}
                              />
                            )}
                            payeeExtra={<FlagTag colour={txn.flag_color} name={namedFlagLabel(colourNamesByAccountId.get(txn.account_id), txn.flag_color, txn.flag_name)} />}
                            flagNames={ledgerFlagNames(colourNamesByAccountId.get(flagAccountId(txn)) ?? {})}
                            onConfirm={() => void confirmAmount(txn)}
                            confirming={writeLocked || mutatingId === txn.id}
                          />,
                          ...(txn.id === splitEditorId ? [] : txn.subtransactions ?? []).map((sub) => (
                            <RegisterEditableRow
                              key={sub.id}
                              row={{ kind: "split-line", parent: txn, lineId: sub.id }}
                              surface={rowSurface}
                              leading={null}
                              account={null}
                              status={null}
                            />
                          )),
                        ]}
                      />
                    )}
                    {registerWindow.segments.map((segment) => segment.kind === "gap" ? (
                      <tr
                        key={segment.key}
                        ref={segment.key === "gap-0" ? registerWindow.anchorRef : undefined}
                        className="register-window-gap"
                        aria-hidden="true"
                      >
                        <td colSpan={9} style={{ height: segment.height }} />
                      </tr>
                    ) : rows.slice(segment.start, segment.end).map((txn) => {
                      const editing = editingRowId === txn.id;
                      const linked = deepLink.kind === "valid" && txn.id === deepLinkedTransactionId;
                      return (
                        <PostedRegisterRows
                          key={txn.id}
                          txn={txn}
                          surface={editing ? rowSurface : idleRowSurface}
                          selected={selectedRowIdSet.has(txn.id)}
                          selectDisabled={mutationBusy}
                          busy={writeLocked || mutatingId === txn.id}
                          approving={approvalSession.pending.has(txn.id)}
                          flagLabel={namedFlagLabel(colourNamesByAccountId.get(txn.account_id), txn.flag_color, txn.flag_name)}
                          flagNames={editing
                            ? ledgerFlagNames(colourNamesByAccountId.get(flagAccountId(txn)) ?? {})
                            : flagNamesByAccountId.get(txn.account_id) ?? NO_FLAG_NAMES}
                          canDuplicate={duplicateFor(txn) !== undefined}
                          splitOpen={txn.id === splitEditorId}
                          targeted={linked && deepLink.link.subtransactionId === null}
                          targetedLineId={linked ? deepLink.link.subtransactionId : null}
                          actions={rowActionsRef}
                        />
                      );
                    }))}
                  </tbody>
                </table>
                {rows.length === 0 && !page.filling && !confirmationRowsPending && compose.status !== "open" && !showScheduledDisclosure && (
                  <div className="register-empty-state">
                    <p className="status-title">{emptyMessage}</p>
                    <p className="status-detail">{emptyDetail}</p>
                  </div>
                )}
              </div>
            ) : page.filling ? null : (
              <StatusPanel title={emptyMessage}>{emptyDetail}</StatusPanel>
            )}
            <div className="register-footer" ref={footerRef}>
              <span className="register-footer-meta">
                {footerMetaWithMore}
                {olderTapNote && " · "}
                <span role="status">{olderTapNote ?? ""}</span>
              </span>
              <span className="register-hint">Double-click a cell or press Enter to edit · Esc cancels · Shift-click selects a range</span>
              {hasMoreToLoad && (
                <button
                  type="button"
                  className="register-load-more-button"
                  onClick={olderWalkStalled ? searchFurtherBack : () => void loadOlder()}
                  disabled={registerQuery ? searchPage.loadingMore : page.loadingMore}
                >
                  {registerQuery
                    ? (searchPage.loadingMore ? "Loading older matches…" : "Load older matches")
                    : page.loadingMore
                      ? "Loading older transactions…"
                      : olderWalkStalled ? "Search further back" : "Load older transactions"}
                </button>
              )}
            </div>
            </>
          )}
        </section>
      )}
    </>
  );
}

/** The transaction whose register row (or split line) holds `target`. */
function registerRowIdFromDom(target: EventTarget, rows: readonly Transaction[]): string | null {
  const row = (target as Partial<Element>).closest?.("tr[id^='register-row-']");
  if (!row) return null;
  return rows.find((txn) => {
    const id = registerRowDomId({ kind: "posted", transaction: txn });
    return row.id === id || row.id.startsWith(`${id}-`);
  })?.id ?? null;
}

interface PostedRowActions {
  select(id: string, extend: boolean): void;
  remove(txn: Transaction): void;
  duplicate(txn: Transaction): void;
  toggleCleared(txn: Transaction): void;
  approve(id: string): void;
  confirm(txn: Transaction): void;
}

/**
 * One posted row and its split lines. Memoised on plain values and the row's
 * own transaction, with actions read through a ref, so the register re-renders
 * only the rows whose data or state changed.
 */
const PostedRegisterRows = memo(function PostedRegisterRows({
  txn, surface, selected, selectDisabled, busy, approving, flagLabel, flagNames, canDuplicate, splitOpen, targeted, targetedLineId, actions,
}: {
  txn: Transaction;
  surface: RowEditSurface;
  selected: boolean;
  selectDisabled: boolean;
  busy: boolean;
  approving: boolean;
  flagLabel: string | undefined;
  flagNames: Record<string, string>;
  canDuplicate: boolean;
  splitOpen: boolean;
  targeted: boolean;
  targetedLineId: string | null;
  actions: RefObject<PostedRowActions>;
}) {
  return (
    <>
      <RegisterEditableRow
        row={{ kind: "posted", transaction: txn }}
        surface={surface}
        leading={!txn.deleted ? (
          <input
            type="checkbox"
            checked={selected}
            onClick={(event) => actions.current.select(txn.id, event.shiftKey)}
            onChange={() => {}}
            disabled={selectDisabled}
            aria-label={`Select ${txn.payee_name ?? (txn.transfer_account_id ? "transfer" : "transaction")} on ${formatDate(txn.date)}`}
          />
        ) : null}
        account={txn.account_name}
        onDelete={() => actions.current.remove(txn)}
        onDuplicate={canDuplicate ? () => actions.current.duplicate(txn) : undefined}
        status={(
          <ClearedStatus
            transaction={txn}
            busy={busy}
            onToggle={() => actions.current.toggleCleared(txn)}
            onApprove={() => actions.current.approve(txn.id)}
            approving={approving}
          />
        )}
        payeeExtra={<FlagTag colour={txn.flag_color} name={flagLabel} />}
        flagNames={flagNames}
        onConfirm={() => actions.current.confirm(txn)}
        confirming={busy}
        targeted={targeted}
      />
      {(splitOpen ? [] : txn.subtransactions ?? []).map((sub) => (
        <RegisterEditableRow
          key={sub.id}
          row={{ kind: "split-line", parent: txn, lineId: sub.id }}
          surface={surface}
          leading={null}
          account={null}
          status={null}
          targeted={targetedLineId === sub.id}
        />
      ))}
    </>
  );
});

// Every amount is in the plan's one currency (see `configureMoney`), so a
// plain sum is safe.
function flowTotals(rows: ReadonlyArray<{ amount: number }>): { inflow: number; outflow: number; net: number } {
  return rows.reduce(
    (summary, txn) => {
      if (txn.amount < 0) {
        summary.outflow += Math.abs(txn.amount);
      } else {
        summary.inflow += txn.amount;
      }
      summary.net += txn.amount;
      return summary;
    },
    { inflow: 0, outflow: 0, net: 0 },
  );
}

function balanceTone(value: number): string {
  return value > 0 ? "figure-positive" : value < 0 ? "figure-negative" : "";
}

function ReviewFigure({ label, value, tone }: { label: string; value: string; tone?: "negative" }) {
  return (
    <div className="reconcile-figure">
      <span className="figure-label">{label}</span>
      <span className={tone === "negative" ? "figure-value figure-negative" : "figure-value"}>{value}</span>
    </div>
  );
}

function isReconciliationMismatchDetail(value: unknown): value is ReconciliationMismatchDetail {
  if (!value || typeof value !== "object") {
    return false;
  }
  const detail = value as Record<string, unknown>;
  return typeof detail.current_reconciled_balance === "number"
    && typeof detail.projected_reconciled_balance === "number"
    && typeof detail.statement_balance === "number"
    && typeof detail.difference === "number";
}

function reconciliationKey(accountId: string, statementDate: string, statementBalance: number, seed: string): string {
  return `reconcile-${seed}-${stableHash(`${accountId}:${statementDate}:${statementBalance}`)}`;
}

function reconciliationSuccess(result: AccountReconciliationResult): string {
  const accountName = result.account?.name ?? "account";
  const count = result.reconciled_transaction_count;
  return `${accountName} reconciled through ${formatDate(result.statement_date)}. ${count} cleared transaction${count === 1 ? "" : "s"} matched ${formatMoney(result.statement_balance)}.`;
}

type FollowUpList = "needs_confirmation" | "to_claim";

function matchesFollowUp(txn: Transaction, list: FollowUpList | null): boolean {
  if (list === "needs_confirmation") return txn.needs_confirmation === true;
  if (list === "to_claim") return txn.claim_status === "to_claim";
  return true;
}

/**
 * One follow-up list, read whole. Every write changes the queue's key, so its
 * data is briefly null while it reloads. The last rows for the same scope stay
 * meanwhile, so the pill and the filtered list do not blank out (and an open
 * row edit is not dropped).
 */
function useFollowUpQueue(
  key: { planId: string; selectedAccountId: string | null; refreshGeneration: number; validatedKnowledge: unknown; cacheEpoch: unknown },
  type: FollowUpList,
): { rows: Transaction[] | null; error: string | null } {
  const queue = useApi<Transaction[]>(
    JSON.stringify({ ...key, followUpQueue: type }),
    () => fetchTransactionQueue(key.planId, key.selectedAccountId, {}, type),
  );
  const scope = `${key.planId}:${key.selectedAccountId ?? ""}`;
  const last = useRef<{ scope: string; rows: Transaction[] } | null>(null);
  if (queue.data) last.current = { scope, rows: queue.data };
  return {
    rows: queue.data ?? (last.current?.scope === scope ? last.current.rows : null),
    error: queue.error,
  };
}
