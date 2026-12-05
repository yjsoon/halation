import XCTest
@testable import HowMuch

final class IncomeVsSpendingMathsTests: XCTestCase {
  /// The month-to-date card must read the same days the overview asked the
  /// server for. On a non-Gregorian device calendar the month starts mid
  /// Gregorian month, and the server keys days by ISO date (PR #340 review).
  func testMonthToDateReadsTheRequestedDaysOnAHebrewCalendar() {
    let hebrew = Calendar(identifier: .hebrew)
    let now = ISO8601DateFormatter().date(from: "2026-10-16T12:00:00Z")!
    var keys: [String] = []
    var day = now.startOfMonth(calendar: hebrew)
    while day <= now {
      keys.append(day.isoDateString)
      day = hebrew.date(byAdding: .day, value: 1, to: day)!
    }
    let spending = DailySpending(
      monthStart: now.startOfMonth(calendar: hebrew).isoDateString,
      all: IncomeVsSpendingReport(
        interval: "day",
        periods: keys.map { period($0, income: 0, spending: 10_000, net: -10_000, cumulative: 0) }
      ),
      quiet: nil
    )
    let pace = MonthToDate(spending, includeQuiet: false, now: now, calendar: hebrew)
    XCTAssertEqual(pace?.daily.count, keys.count)
    XCTAssertEqual(pace?.total, keys.count * 10_000)
    XCTAssertEqual(pace?.today, 10_000)
  }

  /// Earned is the income the server reports once refunds are netted: an
  /// inflow is then either earned or a refund, never both and never neither.
  /// Hiding quiet groups applies to spending and leaves earned alone.
  func testMonthToDateEarnedIsTheIncomeNetOfRefunds() {
    let now = ISO8601DateFormatter().date(from: "2026-10-03T12:00:00Z")!
    let days = [
      period("2026-10-01", income: 5_000_000, spending: 30_000, net: 4_970_000, cumulative: 4_970_000),
      period("2026-10-03", income: 12_500, spending: 60_000, net: -47_500, cumulative: 4_922_500),
    ]
    let quiet = IncomeVsSpendingReport(
      interval: "day",
      periods: [period("2026-10-01", income: 5_000_000, spending: 20_000, net: 4_980_000, cumulative: 4_980_000)]
    )
    let spending = DailySpending(
      monthStart: "2026-10-01",
      all: IncomeVsSpendingReport(interval: "day", periods: days, netRefunds: true),
      quiet: quiet
    )
    let hidingQuiet = MonthToDate(spending, includeQuiet: false, now: now)
    XCTAssertEqual(hidingQuiet?.total, 70_000)
    XCTAssertEqual(hidingQuiet?.earned, 5_012_500)
    XCTAssertEqual(MonthToDate(spending, includeQuiet: true, now: now)?.earned, 5_012_500)
    // A server from before the option, or reports cached before it, count
    // refunds as income: show no earned figure, not one with refunds in it.
    for answered in [false, nil] as [Bool?] {
      let bySign = DailySpending(
        monthStart: "2026-10-01",
        all: IncomeVsSpendingReport(interval: "day", periods: days, netRefunds: answered),
        quiet: quiet
      )
      XCTAssertNil(MonthToDate(bySign, includeQuiet: false, now: now)?.earned)
    }
  }

  /// Refunds come out of spent: the overview asks the server to net them, so
  /// a day with a refund and no spending is negative and lowers the month.
  /// A refund in a quiet group is hidden with that group's spending.
  func testMonthToDateKeepsADaysNetRefund() {
    let now = ISO8601DateFormatter().date(from: "2026-10-03T12:00:00Z")!
    let spending = DailySpending(
      monthStart: "2026-10-01",
      all: IncomeVsSpendingReport(
        interval: "day",
        periods: [
          period("2026-10-01", income: 0, spending: 120_000, net: -120_000, cumulative: -120_000),
          period("2026-10-02", income: 0, spending: 10_000, net: -10_000, cumulative: -130_000),
          period("2026-10-03", income: 0, spending: -50_000, net: 50_000, cumulative: -80_000),
        ]
      ),
      quiet: IncomeVsSpendingReport(
        interval: "day",
        periods: [period("2026-10-02", income: 0, spending: -5_000, net: 5_000, cumulative: 5_000)]
      )
    )
    let pace = MonthToDate(spending, includeQuiet: false, now: now)
    XCTAssertEqual(pace?.daily, [120_000, 15_000, -50_000])
    XCTAssertEqual(pace?.today, -50_000)
    XCTAssertEqual(pace?.total, 85_000)
    XCTAssertEqual(MonthToDate(spending, includeQuiet: true, now: now)?.total, 80_000)
  }

  /// A category refunded more than it spent has a negative amount. It takes
  /// no part of the share bar, and the other categories still fill it.
  func testShareBarLeavesOutACategoryRefundedMoreThanItSpent() {
    func row(_ id: String, _ amount: Int) -> SpendingBreakdownGroup {
      SpendingBreakdownGroup(
        categoryID: id, categoryName: id, categoryGroupID: "grp", categoryGroupName: "Everyday",
        amount: amount, share: 0, transactionCount: 1
      )
    }
    let rows = [row("groceries", 300_000), row("dining", 100_000), row("gifts", -30_000)]
    XCTAssertEqual(ReflectMaths.shareSegments(rows, limit: 5).map(\.fraction), [0.75, 0.25])
    XCTAssertEqual(ReflectMaths.shareSegments(rows, limit: 1).map(\.fraction), [0.75, 0.25])
  }

  func testActivityIsMatchedByPeriodPrefix() {
    let periods = [
      period("2025-11", income: 100, spending: 40, net: 60, cumulative: 60),
      period("2025-12", income: 80, spending: 90, net: -10, cumulative: 50),
      period("2026-01", income: 50, spending: 10, net: 40, cumulative: 90),
      period("2026-02", income: 20, spending: 5, net: 15, cumulative: 105),
    ]
    XCTAssertFalse(IncomeVsSpendingMaths.hasActivity(periods: periods, matching: "2027"))
    XCTAssertTrue(IncomeVsSpendingMaths.hasActivity(periods: periods, matching: "2026"))
  }

  func testFirstJanuaryHasNoActivityWhenCachedPeriodsAreLastYear() {
    let trailing = [
      period("2025-02", income: 10, spending: 0, net: 10, cumulative: 10),
      period("2025-12", income: 10, spending: 0, net: 10, cumulative: 20),
    ]
    XCTAssertFalse(IncomeVsSpendingMaths.hasActivity(periods: trailing, matching: "2026"))
  }

  /// Only zero income becomes the dash. Overspending stays a negative rate
  /// however deep it goes, so a month like $26.40 in / $525.31 out is not
  /// shown the same way as a month with no income at all.
  func testSavingsRateDashesZeroIncomeOnly() {
    XCTAssertEqual(IncomeVsSpendingMaths.savingsRateLabel(net: 1_750_000, income: 8_200_000), "21.3%")
    XCTAssertEqual(IncomeVsSpendingMaths.savingsRateLabel(net: -450_000, income: 3_630_000), "-12.4%")
    XCTAssertEqual(IncomeVsSpendingMaths.savingsRateLabel(net: -100, income: 0), "—")
    XCTAssertEqual(IncomeVsSpendingMaths.savingsRateLabel(net: -100, income: 100), "-100.0%")
    XCTAssertEqual(IncomeVsSpendingMaths.savingsRateLabel(net: -101, income: 100), "-101.0%")
    XCTAssertEqual(IncomeVsSpendingMaths.savingsRateLabel(net: -350, income: 100), "-350.0%")
    XCTAssertEqual(IncomeVsSpendingMaths.savingsRateLabel(net: 99_999, income: 100_000), "99.9%")
    XCTAssertEqual(IncomeVsSpendingMaths.savingsRateLabel(net: 100, income: 100), "100.0%")
    XCTAssertEqual(IncomeVsSpendingMaths.savingsPhrase(net: 1_750_000, income: 8_200_000), "21% saved")
    XCTAssertEqual(IncomeVsSpendingMaths.savingsPhrase(net: -450_000, income: 3_630_000), "12% overspent")
    XCTAssertEqual(IncomeVsSpendingMaths.savingsPhrase(net: -400, income: 100_000), "< 1% overspent")
    XCTAssertEqual(IncomeVsSpendingMaths.savingsPhrase(net: 0, income: 100), "Broke even")
    XCTAssertEqual(IncomeVsSpendingMaths.savingsPhrase(net: 99_700, income: 100_000), "> 99% saved")
    XCTAssertEqual(IncomeVsSpendingMaths.savingsPhrase(net: 100, income: 100), "100% saved")
    XCTAssertNil(IncomeVsSpendingMaths.savingsPhrase(net: -100, income: 0))
  }

  /// A row clipped by the range is named by what it covers, not by the whole
  /// period. Last 12 Months by year used to show a "2025" row that was only
  /// November and December; a year-to-date header read "1–23 Oct so far".
  func testClippedPeriodsAreNamedByTheirSpan() {
    let today = "2026-10-23"
    let clippedYear = IncomeVsSpendingMaths.PeriodRow(
      period: "2025", from: "2025-11-01", to: "2025-12-31", income: 1, spending: 0, net: 1, isEmpty: false
    )
    XCTAssertEqual(
      IncomeVsSpendingMaths.periodTitle(clippedYear, interval: .year, today: today),
      IncomeVsSpendingMaths.PeriodTitle(text: "Nov–Dec 2025", soFar: false)
    )
    let currentYear = IncomeVsSpendingMaths.PeriodRow(
      period: "2026", from: "2026-01-01", to: today, income: 1, spending: 0, net: 1, isEmpty: false
    )
    XCTAssertEqual(
      IncomeVsSpendingMaths.periodTitle(currentYear, interval: .year, today: today),
      IncomeVsSpendingMaths.PeriodTitle(text: "2026", soFar: true)
    )
    XCTAssertEqual(IncomeVsSpendingMaths.spanLabel(from: "2026-01-01", to: today), "1 Jan – 23 Oct 2026")
    let wholeMonth = IncomeVsSpendingMaths.PeriodRow(
      period: "2026-03", from: "2026-03-01", to: "2026-03-31", income: 1, spending: 0, net: 1, isEmpty: false
    )
    XCTAssertEqual(IncomeVsSpendingMaths.periodTitle(wholeMonth, interval: .month, today: today).text, "March 2026")
    let partialMonth = IncomeVsSpendingMaths.PeriodRow(
      period: "2026-10", from: "2026-10-15", to: today, income: 1, spending: 0, net: 1, isEmpty: false
    )
    XCTAssertEqual(
      IncomeVsSpendingMaths.periodTitle(partialMonth, interval: .month, today: today),
      IncomeVsSpendingMaths.PeriodTitle(text: "15–23 Oct 2026", soFar: true)
    )
    // SQLite's %W splits a week at the year boundary, so the two stubs are
    // named by their dates. A week whose window ended before today is done.
    let lastWeekOfYear = IncomeVsSpendingMaths.PeriodRow(
      period: "2025-W52", from: "2025-12-29", to: "2025-12-31", income: 1, spending: 0, net: 1, isEmpty: false
    )
    XCTAssertEqual(IncomeVsSpendingMaths.periodTitle(lastWeekOfYear, interval: .week, today: today).text, "29–31 Dec 2025")
    let firstStub = IncomeVsSpendingMaths.PeriodRow(
      period: "2026-W00", from: "2026-01-01", to: "2026-01-04", income: 1, spending: 0, net: 1, isEmpty: false
    )
    XCTAssertEqual(IncomeVsSpendingMaths.periodTitle(firstStub, interval: .week, today: today).text, "1–4 Jan 2026")
    let secondWeek = IncomeVsSpendingMaths.PeriodRow(
      period: "2026-W01", from: "2026-01-05", to: "2026-01-11", income: 0, spending: 0, net: 0, isEmpty: true
    )
    XCTAssertEqual(
      IncomeVsSpendingMaths.startDayAxisLabels(rows: [lastWeekOfYear, firstStub, secondWeek]),
      ["Dec", "Jan", "5"]
    )
    let currentWeekStoppedEarly = IncomeVsSpendingMaths.PeriodRow(
      period: "2026-W42", from: "2026-10-19", to: "2026-10-20", income: 1, spending: 0, net: 1, isEmpty: false
    )
    XCTAssertEqual(
      IncomeVsSpendingMaths.periodTitle(currentWeekStoppedEarly, interval: .week, today: today),
      IncomeVsSpendingMaths.PeriodTitle(text: "19–20 Oct 2026", soFar: false)
    )
    XCTAssertEqual(IncomeVsSpendingMaths.spanLabel(from: "2025-12-29", to: "2026-01-04"), "29 Dec 2025 – 4 Jan 2026")
    XCTAssertEqual(IncomeVsSpendingMaths.spanLabel(from: "2025-11-01", to: "2026-04-30"), "Nov 2025 – Apr 2026")
    XCTAssertEqual(IncomeVsSpendingMaths.spanLabel(from: "2024-01-01", to: "2026-12-31"), "2024–2026")
    XCTAssertEqual(IncomeVsSpendingMaths.spanLabel(from: "2026-02-28", to: "2026-02-28"), "28 Feb 2026")
    // All Time infers the current month's end, so the row keeps its name and
    // still reads "so far"; a custom range that stops before today does not.
    let allTimeCurrent = IncomeVsSpendingMaths.PeriodRow(
      period: "2026-10", from: "2026-10-01", to: "2026-10-31", income: 1, spending: 0, net: 1, isEmpty: false
    )
    XCTAssertEqual(
      IncomeVsSpendingMaths.periodTitle(allTimeCurrent, interval: .month, today: today),
      IncomeVsSpendingMaths.PeriodTitle(text: "October 2026", soFar: true)
    )
    let stoppedEarly = IncomeVsSpendingMaths.PeriodRow(
      period: "2026-10", from: "2026-10-01", to: "2026-10-20", income: 1, spending: 0, net: 1, isEmpty: false
    )
    XCTAssertEqual(
      IncomeVsSpendingMaths.periodTitle(stoppedEarly, interval: .month, today: today),
      IncomeVsSpendingMaths.PeriodTitle(text: "1–20 Oct 2026", soFar: false)
    )
  }

  /// By day over a year is hundreds of periods the paired chart cannot
  /// draw, so long windows lose the finer groupings and fall back.
  func testLongWindowsDropDayAndWeekGroupings() {
    XCTAssertEqual(IncomeVsSpendingMaths.allowedIntervals(from: "2026-10-01", to: "2026-10-31"), [.day, .week, .month, .year])
    XCTAssertEqual(IncomeVsSpendingMaths.allowedIntervals(from: "2026-05-01", to: "2026-10-23"), [.week, .month, .year])
    XCTAssertEqual(IncomeVsSpendingMaths.allowedIntervals(from: "2026-01-01", to: "2026-10-23"), [.month, .year])
    XCTAssertEqual(IncomeVsSpendingMaths.allowedIntervals(from: "2024-01-01", to: "2026-10-23"), [.month, .year])
    XCTAssertEqual(IncomeVsSpendingMaths.allowedIntervals(from: nil, to: nil), [.month, .year])
    XCTAssertEqual(IncomeVsSpendingMaths.effectiveInterval(.day, allowed: [.week, .month, .year]), .week)
    XCTAssertEqual(IncomeVsSpendingMaths.effectiveInterval(.year, allowed: [.month, .year]), .year)
  }

  func testZeroFillInsertsEmptyMonthsBetweenFirstAndLastInRange() {
    let periods = [
      period("2026-01", income: 10, spending: 2, net: 8, cumulative: 8),
      period("2026-03", income: 4, spending: 1, net: 3, cumulative: 11),
    ]
    let rows = IncomeVsSpendingMaths.zeroFill(
      periods: periods,
      interval: .month,
      from: "2026-01-01",
      to: "2026-03-31"
    )
    XCTAssertEqual(rows.map(\.period), ["2026-01", "2026-02", "2026-03"])
    XCTAssertEqual(rows[1].isEmpty, true)
    XCTAssertEqual(rows[1].income, 0)
    XCTAssertEqual(rows[1].spending, 0)
    XCTAssertEqual(rows[0].from, "2026-01-01")
    XCTAssertEqual(rows[0].to, "2026-01-31")
    XCTAssertEqual(rows[2].from, "2026-03-01")
    XCTAssertEqual(rows[2].to, "2026-03-31")
  }

  func testSqliteWeekKeysMatchKnownSQLiteValues() {
    XCTAssertEqual(IncomeVsSpendingMaths.sqliteWeekKey(for: "2026-01-01"), "2026-W00")
    XCTAssertEqual(IncomeVsSpendingMaths.sqliteWeekKey(for: "2026-01-05"), "2026-W01")
    XCTAssertEqual(IncomeVsSpendingMaths.sqliteWeekKey(for: "2026-06-08"), "2026-W23")
    XCTAssertEqual(IncomeVsSpendingMaths.sqliteWeekKey(for: "2026-12-31"), "2026-W52")
  }

  /// Failure mode: when 1 January is a Monday, SQLite starts that year at W01,
  /// so every client week key that year is one behind the server's.
  func testSqliteWeekKeysWhenFirstJanuaryIsAMonday() {
    XCTAssertEqual(IncomeVsSpendingMaths.sqliteWeekKey(for: "2024-01-01"), "2024-W01")
    XCTAssertEqual(IncomeVsSpendingMaths.sqliteWeekKey(for: "2024-01-07"), "2024-W01")
    XCTAssertEqual(IncomeVsSpendingMaths.sqliteWeekKey(for: "2024-01-08"), "2024-W02")
    XCTAssertEqual(IncomeVsSpendingMaths.sqliteWeekKey(for: "2029-01-01"), "2029-W01")
    XCTAssertEqual(IncomeVsSpendingMaths.sqliteWeekKey(for: "2023-01-01"), "2023-W00")
    XCTAssertEqual(IncomeVsSpendingMaths.sqliteWeekKey(for: "2023-01-02"), "2023-W01")
  }

  func testYearSectionsNewestYearFirstWhenRowsAreNewestFirst() {
    let rows = IncomeVsSpendingMaths.zeroFill(
      periods: [
        period("2025-12", income: 10, spending: 0, net: 10, cumulative: 10),
        period("2026-01", income: 4, spending: 1, net: 3, cumulative: 13),
      ],
      interval: .month,
      from: "2025-12-01",
      to: "2026-01-31"
    ).reversed()
    let sections = IncomeVsSpendingMaths.yearSections(rows: Array(rows))
    XCTAssertEqual(sections.map(\.year), ["2026", "2025"])
    XCTAssertEqual(sections[0].net, 3)
    XCTAssertEqual(sections[1].net, 10)
  }

  /// A row's own bounds already match the window that produced its figures, so
  /// the drill-down must cover the whole row. Clamping to today dropped
  /// future-dated activity the row counts, and trapped outright on a period
  /// that starts after today (All Time or a custom range reaching forward,
  /// plus any future-dated transaction).
  func testDrillDownRangeCoversTheWholeRowAndNeverTraps() {
    let future = IncomeVsSpendingMaths.PeriodRow(
      period: "2026-12", from: "2026-12-01", to: "2026-12-31", income: 0, spending: 500, net: -500, isEmpty: false
    )
    XCTAssertEqual(IncomeVsSpendingMaths.drillDownRange(future), ("2026-12-01" ... "2026-12-31"))

    let current = IncomeVsSpendingMaths.PeriodRow(
      period: "2026-10", from: "2026-10-01", to: "2026-10-31", income: 100, spending: 0, net: 100, isEmpty: false
    )
    XCTAssertEqual(IncomeVsSpendingMaths.drillDownRange(current), ("2026-10-01" ... "2026-10-31"))

    let inverted = IncomeVsSpendingMaths.PeriodRow(
      period: "2026-11", from: "2026-11-30", to: "2026-11-01", income: 0, spending: 0, net: 0, isEmpty: true
    )
    XCTAssertEqual(IncomeVsSpendingMaths.drillDownRange(inverted), ("2026-11-30" ... "2026-11-30"))
  }

  func testRegisterFilterExcludesPlainTransfersAndRespectsSign() throws {
    let salary = try transaction(id: "in", amount: 8_000, categoryID: "salary", payeeID: "acme")
    let coffee = try transaction(id: "out", amount: -2_000, categoryID: "dining", payeeID: "cafe")
    let transfer = try transaction(
      id: "xfer", amount: -1_000, categoryID: nil, payeeID: nil,
      transferAccountID: "savings", transferTransactionID: "mirror"
    )
    let uncategorised = try transaction(id: "misc", amount: -500, categoryID: nil, payeeID: nil)

    XCTAssertTrue(RegisterReportFilter.include(salary, amountFilter: .income, excludePlainTransfers: true))
    XCTAssertFalse(RegisterReportFilter.include(salary, amountFilter: .spending, excludePlainTransfers: true))
    XCTAssertTrue(RegisterReportFilter.include(coffee, amountFilter: .spending, excludePlainTransfers: true))
    XCTAssertFalse(RegisterReportFilter.include(transfer, amountFilter: .spending, excludePlainTransfers: true))
    XCTAssertTrue(RegisterReportFilter.include(
      uncategorised,
      categoryID: CategoryGroup.uncategorisedCategoryID,
      amountFilter: .spending,
      excludePlainTransfers: true
    ))
    XCTAssertFalse(RegisterReportFilter.include(
      transfer,
      categoryID: CategoryGroup.uncategorisedCategoryID,
      amountFilter: .spending,
      excludePlainTransfers: true
    ))
    XCTAssertTrue(RegisterReportFilter.include(salary, payeeID: "acme", amountFilter: .income, excludePlainTransfers: true))
    XCTAssertTrue(RegisterReportFilter.include(uncategorised, missingPayee: true, amountFilter: .spending, excludePlainTransfers: true))
    XCTAssertFalse(RegisterReportFilter.include(salary, missingPayee: true, amountFilter: .income, excludePlainTransfers: true))
  }

  /// `No payee` is the API's label for the missing-payee bucket, not a reserved
  /// name. A real payee called that must still match by id, and a snapshot name
  /// must still match by name.
  func testRegisterFilterMatchesARealPayeeNamedNoPayee() throws {
    let awkward = try transaction(id: "awkward", amount: 9_000, categoryID: "salary", payeeID: "p-no-payee")
    let anonymous = try transaction(id: "anon", amount: 7_000, categoryID: "salary", payeeID: nil)

    XCTAssertTrue(RegisterReportFilter.include(
      awkward, payeeID: "p-no-payee", payeeName: "No payee", amountFilter: .income, excludePlainTransfers: true
    ))
    XCTAssertFalse(RegisterReportFilter.include(
      anonymous, payeeID: "p-no-payee", payeeName: "No payee", amountFilter: .income, excludePlainTransfers: true
    ))
    XCTAssertTrue(RegisterReportFilter.include(
      anonymous, payeeName: "No payee", missingPayee: true, amountFilter: .income, excludePlainTransfers: true
    ))
    XCTAssertFalse(RegisterReportFilter.include(
      awkward, payeeName: "No payee", missingPayee: true, amountFilter: .income, excludePlainTransfers: true
    ))
  }

  /// The report coalesces a split line's category to the parent's, so a split
  /// whose lines inherit a real category is not Uncategorised spending.
  func testRegisterFilterUncategorisedFollowsTheParentCategoryOnSplits() throws {
    let inheriting = try transaction(
      id: "split-inherit", amount: -8_000, categoryID: "groceries", payeeID: "market",
      subtransactions: [["id": "a", "amount": -5_000], ["id": "b", "amount": -3_000]]
    )
    let genuinelyUncategorised = try transaction(
      id: "split-uncat", amount: -8_000, categoryID: nil, payeeID: "market",
      subtransactions: [["id": "a", "amount": -5_000], ["id": "b", "amount": -3_000, "categoryId": "dining"]]
    )

    XCTAssertFalse(RegisterReportFilter.include(
      inheriting, categoryID: CategoryGroup.uncategorisedCategoryID, amountFilter: .spending, excludePlainTransfers: true
    ))
    XCTAssertTrue(RegisterReportFilter.include(
      inheriting, categoryID: "groceries", amountFilter: .spending, excludePlainTransfers: true
    ))
    XCTAssertTrue(RegisterReportFilter.include(
      genuinelyUncategorised, categoryID: CategoryGroup.uncategorisedCategoryID, amountFilter: .spending,
      excludePlainTransfers: true
    ))
  }

  /// A payee's income counts lines: an inflow filed under a category the
  /// report counted as income. A split is listed for such a line, not for an
  /// inflow on one line and an income category on another.
  func testRegisterFilterListsIncomeByTheLine() throws {
    let income: Set<String> = [CategoryGroup.uncategorisedCategoryID, "salary"]
    let pay = try transaction(id: "pay", amount: 8_000, categoryID: "salary", payeeID: "acme")
    let cashback = try transaction(id: "cashback", amount: 500, categoryID: nil, payeeID: "acme")
    let refund = try transaction(id: "refund", amount: 300, categoryID: "groceries", payeeID: "acme")
    // Pay clawed back under Salary beside a grocery refund: no line is income.
    let clawback = try transaction(
      id: "clawback", amount: -700, categoryID: nil, payeeID: "acme",
      subtransactions: [["id": "a", "amount": -1_000, "categoryId": "salary"], ["id": "b", "amount": 300, "categoryId": "groceries"]]
    )
    // The same with a fee that has no category, as its parent has none.
    let feeAndRefund = try transaction(
      id: "fee", amount: -200, categoryID: nil, payeeID: "acme",
      subtransactions: [["id": "a", "amount": -500], ["id": "b", "amount": 300, "categoryId": "groceries"]]
    )
    // Pay and a refund on one slip: the pay line takes the parent's category
    // and is income, so the whole row is listed.
    let payAndRefund = try transaction(
      id: "slip", amount: 8_300, categoryID: "salary", payeeID: "acme",
      subtransactions: [["id": "a", "amount": 8_000], ["id": "b", "amount": 300, "categoryId": "groceries"]]
    )

    let listed = [pay, cashback, refund, clawback, feeAndRefund, payAndRefund].map {
      RegisterReportFilter.include(
        $0, categoryIDs: income, payeeID: "acme", amountFilter: .income, excludePlainTransfers: true
      )
    }
    XCTAssertEqual(listed, [true, true, false, false, false, true])
  }

  private func period(_ key: String, income: Int, spending: Int, net: Int, cumulative: Int) -> IncomeVsSpendingPeriod {
    IncomeVsSpendingPeriod(period: key, income: income, spending: spending, net: net, cumulativeNet: cumulative)
  }

  private func transaction(
    id: String,
    amount: Int,
    categoryID: String?,
    payeeID: String?,
    transferAccountID: String? = nil,
    transferTransactionID: String? = nil,
    subtransactions: [[String: Any]] = []
  ) throws -> Transaction {
    let lines = subtransactions.map { line -> [String: Any] in
      var line = line
      line["transactionId"] = id
      line["deleted"] = line["deleted"] ?? false
      return line
    }
    var object: [String: Any] = [
      "id": id, "date": "2026-06-10", "amount": amount, "cleared": "uncleared", "approved": true,
      "accountId": "cash", "accountName": "Cash", "deleted": false, "subtransactions": lines,
    ]
    if let categoryID { object["categoryId"] = categoryID }
    if let payeeID { object["payeeId"] = payeeID }
    if let transferAccountID { object["transferAccountId"] = transferAccountID }
    if let transferTransactionID { object["transferTransactionId"] = transferTransactionID }
    return try JSONDecoder().decode(Transaction.self, from: JSONSerialization.data(withJSONObject: object))
  }
}
