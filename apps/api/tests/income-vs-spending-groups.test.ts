import { afterEach, describe, expect, test } from "bun:test";
import { nativeHarness, type NativeHarness } from "./helpers/native-harness";

const PLAN = "p";
const JUNE = { from: "2026-06-01", to: "2026-06-30" };

const harnesses: NativeHarness[] = [];
afterEach(() => {
  for (const harness of harnesses.splice(0)) harness.close();
});

async function seedJuneLedger(harness: NativeHarness): Promise<void> {
  const { repo } = harness;
  await repo.upsertPayee(PLAN, { id: "to-cash", name: "Transfer : Cash", transfer_account_id: "cash" });
  await repo.upsertPayee(PLAN, { id: "to-savings", name: "Transfer : Savings", transfer_account_id: "savings" });
  await repo.upsertAccount(PLAN, { id: "cash", name: "Cash", transfer_payee_id: "to-cash" });
  // Tracking so a categorised transfer can keep its category (YNAB only
  // categorises transfers off-budget).
  await repo.upsertAccount(PLAN, {
    id: "savings", name: "Loan", type: "otherAsset", on_budget: false, transfer_payee_id: "to-savings",
  });

  await repo.upsertCategoryGroup(PLAN, { id: "everyday", name: "Everyday" });
  await repo.upsertCategoryGroup(PLAN, { id: "hidden", name: "Hidden Categories" });
  await repo.upsertCategoryGroup(PLAN, { id: "inflow", name: "Inflow" });
  await repo.upsertCategory(PLAN, { id: "groceries", category_group_id: "everyday", name: "Groceries" });
  await repo.upsertCategory(PLAN, { id: "dining", category_group_id: "everyday", name: "Dining" });
  await repo.upsertCategory(PLAN, { id: "hidden-fees", category_group_id: "hidden", name: "Hidden fees" });
  await repo.upsertCategory(PLAN, { id: "salary", category_group_id: "inflow", name: "Salary" });

  await repo.upsertPayee(PLAN, { id: "acme", name: "Acme Corp" });
  await repo.upsertPayee(PLAN, { id: "fairprice", name: "FairPrice" });
  await repo.upsertPayee(PLAN, { id: "cafe", name: "Cafe" });
  await repo.upsertPayee(PLAN, { id: "market", name: "Market" });

  await repo.createTransaction(PLAN, {
    id: "salary", account_id: "cash", date: "2026-06-02", amount: 2_000_000,
    payee_id: "acme", category_id: "salary",
  });
  await repo.createTransaction(PLAN, {
    id: "groceries", account_id: "cash", date: "2026-06-05", amount: -300_000,
    payee_id: "fairprice", category_id: "groceries",
  });
  await repo.createTransaction(PLAN, {
    id: "dining-1", account_id: "cash", date: "2026-06-06", amount: -150_000,
    payee_id: "cafe", category_id: "dining",
  });
  await repo.createTransaction(PLAN, {
    id: "dining-2", account_id: "cash", date: "2026-06-07", amount: -50_000,
    payee_id: "cafe", category_id: "dining",
  });
  await repo.createTransaction(PLAN, {
    id: "hidden-fee", account_id: "cash", date: "2026-06-08", amount: -20_000,
    payee_id: "fairprice", category_id: "hidden-fees",
  });
  await repo.createTransaction(PLAN, {
    id: "uncat-spend", account_id: "cash", date: "2026-06-09", amount: -10_000,
  });
  await repo.createTransaction(PLAN, {
    id: "plain-xfer", account_id: "cash", date: "2026-06-10", amount: -100_000,
    payee_id: "to-savings",
  });
  // One-sided categorised transfer (allowed by the API). autoLink is off so D1
  // does not strip the category the way paired on-budget transfers do.
  await repo.createTransaction(PLAN, {
    id: "cat-xfer", account_id: "cash", date: "2026-06-11", amount: -40_000,
    category_id: "groceries", transfer_account_id: "savings", payee_name: "Transfer : Loan",
  }, { autoLink: false });
  await repo.createTransaction(PLAN, {
    id: "refund", account_id: "cash", date: "2026-06-12", amount: 5_000,
    payee_id: "fairprice", category_id: "groceries",
  });
  await repo.createTransaction(PLAN, {
    id: "split", account_id: "cash", date: "2026-06-13", amount: -80_000,
    payee_id: "market",
    subtransactions: [
      { id: "split-groc", amount: -50_000, category_id: "groceries" },
      { id: "split-dine", amount: -30_000, category_id: "dining" },
    ],
  });
  await repo.createTransaction(PLAN, {
    id: "no-payee-in", account_id: "cash", date: "2026-06-14", amount: 100_000,
    category_id: "salary",
  });
  await repo.createTransaction(PLAN, {
    id: "acme-extra", account_id: "cash", date: "2026-06-15", amount: 20_000,
    payee_id: "acme", category_id: "groceries",
  });
}

describe("income vs spending groups", () => {
  test(`groups reconcile to incomeVsSpending and keep quiet / transfer rules`, async () => {
    const harness = await nativeHarness();
    harnesses.push(harness);
    await seedJuneLedger(harness);

    const periods = await harness.request(
      `/api/reports/income-vs-spending?plan_id=${PLAN}&from=${JUNE.from}&to=${JUNE.to}`,
    ).then((response) => response.json());
    const groups = await harness.request(
      `/api/reports/income-vs-spending-groups?plan_id=${PLAN}&from=${JUNE.from}&to=${JUNE.to}`,
    ).then((response) => response.json());

    expect(periods.data.periods).toHaveLength(1);
    expect(periods.data.periods[0].period).toBe("2026-06");
    // Independent expected totals: income 2_125_000, spending 650_000.
    // Plain 100_000 transfer is excluded; categorised 40_000 transfer is in.
    // Quiet-group Hidden fees 20_000 stays in. Split lines count as lines.
    expect(periods.data.periods[0].income).toBe(2_125_000);
    expect(periods.data.periods[0].spending).toBe(650_000);
    expect(groups.data.income).toBe(2_125_000);
    expect(groups.data.spending).toBe(650_000);
    expect(groups.data.net).toBe(1_475_000);

    const spendingNames = groups.data.spending_by_category.map((row: { category_name: string }) => row.category_name);
    expect(spendingNames).toEqual(["Groceries", "Dining", "Hidden fees", "Uncategorised"]);
    expect(groups.data.spending_by_category[0]).toMatchObject({
      category_id: "groceries", amount: 390_000, transaction_count: 3, share: 390_000 / 650_000,
    });
    expect(groups.data.spending_by_category[1]).toMatchObject({
      category_id: "dining", amount: 230_000, transaction_count: 3, share: 230_000 / 650_000,
    });
    expect(groups.data.spending_by_category[2]).toMatchObject({
      category_id: "hidden-fees", amount: 20_000, transaction_count: 1,
    });
    expect(groups.data.spending_by_category[3]).toMatchObject({
      category_id: "uncategorised", amount: 10_000, transaction_count: 1,
    });

    const payees = groups.data.income_by_payee;
    expect(payees.map((row: { payee_name: string }) => row.payee_name)).toEqual(["Acme Corp", "No payee", "FairPrice"]);
    expect(payees[0]).toMatchObject({
      payee_id: "acme",
      amount: 2_020_000,
      transaction_count: 2,
      category_name: "Multiple categories",
      category_id: null,
      category_count: 2,
    });
    expect(payees[1]).toMatchObject({
      payee_id: null,
      payee_name: "No payee",
      amount: 100_000,
      transaction_count: 1,
      category_name: "Salary",
      category_id: "salary",
    });
    expect(payees[2]).toMatchObject({
      payee_id: "fairprice",
      amount: 5_000,
      transaction_count: 1,
      category_name: "Groceries",
    });

    const incomeCategories = groups.data.income_by_category;
    expect(incomeCategories.map((row: { category_name: string }) => row.category_name)).toEqual(["Salary", "Groceries"]);
    expect(incomeCategories[0]).toMatchObject({ category_id: "salary", amount: 2_100_000, transaction_count: 2 });
    expect(incomeCategories[1]).toMatchObject({ category_id: "groceries", amount: 25_000, transaction_count: 2 });
  });

  test(`empty months, weeks and years return no period rows, and groups stay zero`, async () => {
    const harness = await nativeHarness();
    harnesses.push(harness);
    await seedJuneLedger(harness);

    const emptyMonth = await harness.request(
      `/api/reports/income-vs-spending?plan_id=${PLAN}&from=2026-07-01&to=2026-07-31&interval=month`,
    ).then((response) => response.json());
    const emptyWeek = await harness.request(
      `/api/reports/income-vs-spending?plan_id=${PLAN}&from=2026-07-06&to=2026-07-12&interval=week`,
    ).then((response) => response.json());
    const emptyYear = await harness.request(
      `/api/reports/income-vs-spending?plan_id=${PLAN}&from=2025-01-01&to=2025-12-31&interval=year`,
    ).then((response) => response.json());
    const emptyGroups = await harness.request(
      `/api/reports/income-vs-spending-groups?plan_id=${PLAN}&from=2026-07-01&to=2026-07-31`,
    ).then((response) => response.json());

    expect(emptyMonth.data.periods).toEqual([]);
    expect(emptyWeek.data.periods).toEqual([]);
    expect(emptyYear.data.periods).toEqual([]);
    expect(emptyGroups.data).toEqual({
      income: 0,
      spending: 0,
      net: 0,
      income_by_payee: [],
      income_by_category: [],
      spending_by_category: [],
    });
  });

});

// A refund is an inflow with a category. `net_refunds=true` takes it out of
// income and off spending, by period and by category; the default stays
// sign-based. Expected figures are worked out by hand from the lines below.
describe("net_refunds", () => {
  async function seedRefundLedger(harness: NativeHarness): Promise<void> {
    const { repo } = harness;
    await repo.upsertPayee(PLAN, { id: "to-cash", name: "Transfer : Cash", transfer_account_id: "cash" });
    await repo.upsertPayee(PLAN, { id: "to-card", name: "Transfer : Card", transfer_account_id: "card" });
    await repo.upsertAccount(PLAN, { id: "cash", name: "Cash", transfer_payee_id: "to-cash" });
    await repo.upsertAccount(PLAN, { id: "card", name: "Card", transfer_payee_id: "to-card" });
    await repo.upsertCategoryGroup(PLAN, { id: "everyday", name: "Everyday" });
    await repo.upsertCategoryGroup(PLAN, { id: "hidden", name: "Hidden Categories" });
    await repo.upsertCategoryGroup(PLAN, { id: "internal", name: "Internal Master Category" });
    await repo.upsertCategory(PLAN, { id: "groceries", category_group_id: "everyday", name: "Groceries" });
    await repo.upsertCategory(PLAN, { id: "dining", category_group_id: "everyday", name: "Dining" });
    await repo.upsertCategory(PLAN, { id: "gifts", category_group_id: "everyday", name: "Gifts" });
    await repo.upsertCategory(PLAN, { id: "hidden-fees", category_group_id: "hidden", name: "Hidden fees" });
    await repo.upsertCategory(PLAN, { id: "rta", category_group_id: "internal", name: "Inflow: Ready to Assign" });
    await repo.upsertPayee(PLAN, { id: "acme", name: "Acme Corp" });
    await repo.upsertPayee(PLAN, { id: "fairprice", name: "FairPrice" });

    const add = (id: string, account: string, date: string, amount: number, extra: object = {}) =>
      repo.createTransaction(PLAN, { id, account_id: account, date, amount, ...extra });
    await add("salary", "cash", "2026-06-01", 2_000_000, { payee_id: "acme" });
    await add("salary-rta", "cash", "2026-06-02", 500_000, { payee_id: "acme", category_id: "rta" });
    await add("groceries", "card", "2026-06-03", -300_000, { payee_id: "fairprice", category_id: "groceries" });
    await add("dining", "card", "2026-06-03", -150_000, { category_id: "dining" });
    // A refund on a day with no spending: that day's spending is negative.
    await add("refund-groceries", "card", "2026-06-04", 50_000, { payee_id: "fairprice", category_id: "groceries" });
    await add("hidden-fee", "cash", "2026-06-05", -20_000, { category_id: "hidden-fees" });
    await add("refund-hidden", "cash", "2026-06-05", 5_000, { category_id: "hidden-fees" });
    // A category with a refund and no spending this month.
    await add("refund-gifts", "card", "2026-06-06", 30_000, { category_id: "gifts" });
    await add("card-payment", "cash", "2026-06-07", -100_000, { payee_id: "to-card" });
    await add("split-in", "cash", "2026-06-08", 40_000, {
      subtransactions: [
        { id: "split-earned", amount: 25_000 },
        { id: "split-refund", amount: 15_000, category_id: "groceries" },
      ],
    });
    await add("uncat-spend", "cash", "2026-06-09", -10_000);
  }

  const get = (harness: NativeHarness, path: string, query = "") =>
    harness.request(`/api/reports/${path}?plan_id=${PLAN}&from=${JUNE.from}&to=${JUNE.to}${query}`)
      .then((response) => response.json());

  test("income-vs-spending moves refunds from income to spending and keeps the net", async () => {
    const harness = await nativeHarness();
    harnesses.push(harness);
    await seedRefundLedger(harness);

    // By sign: every inflow is income. 2_000_000 + 500_000 + 50_000 + 5_000 + 30_000 + 40_000.
    const bySign = await get(harness, "income-vs-spending");
    expect(bySign.data.periods).toEqual([
      { period: "2026-06", income: 2_625_000, spending: 480_000, net: 2_145_000, cumulative_net: 2_145_000 },
    ]);

    // Refunds are 50_000 + 5_000 + 30_000 + 15_000 = 100_000.
    const net = await get(harness, "income-vs-spending", "&net_refunds=true");
    expect(net.data.periods).toEqual([
      { period: "2026-06", income: 2_525_000, spending: 380_000, net: 2_145_000, cumulative_net: 2_145_000 },
    ]);

    const days = await get(harness, "income-vs-spending", "&net_refunds=true&interval=day");
    const byDay = Object.fromEntries(days.data.periods.map((row: any) => [row.period, [row.income, row.spending]]));
    expect(byDay).toEqual({
      "2026-06-01": [2_000_000, 0],
      "2026-06-02": [500_000, 0],
      "2026-06-03": [0, 450_000],
      "2026-06-04": [0, -50_000],
      "2026-06-05": [0, 15_000],
      "2026-06-06": [0, -30_000],
      "2026-06-08": [25_000, -15_000],
      "2026-06-09": [0, 10_000],
    });

    // A category filter keeps the rule: only the hidden category's lines.
    const hidden = await get(harness, "income-vs-spending", "&net_refunds=true&category_ids=hidden-fees");
    expect(hidden.data.periods[0]).toMatchObject({ income: 0, spending: 15_000 });
  });

  test("spending-breakdown nets refunds by category and lists a refund-only category", async () => {
    const harness = await nativeHarness();
    harnesses.push(harness);
    await seedRefundLedger(harness);

    const bySign = await get(harness, "spending-breakdown");
    expect(bySign.data.total).toBe(480_000);
    expect(bySign.data.groups.map((row: any) => [row.category_id, row.amount])).toEqual([
      ["groceries", 300_000], ["dining", 150_000], ["hidden-fees", 20_000], ["uncategorised", 10_000],
    ]);

    const net = await get(harness, "spending-breakdown", "&net_refunds=true");
    expect(net.data.total).toBe(380_000);
    expect(net.data.groups.map((row: any) => [row.category_id, row.amount])).toEqual([
      ["groceries", 235_000], ["dining", 150_000], ["hidden-fees", 15_000], ["uncategorised", 10_000], ["gifts", -30_000],
    ]);
    // Shares are of the money spent, so the listed spending adds up to one
    // and a refund-only category has none.
    expect(net.data.groups[0].share).toBe(235_000 / 410_000);
    expect(net.data.groups[4].share).toBe(0);
    // FairPrice: 300_000 less its 50_000 refund. No payee: 150_000 + 20_000
    // + 10_000 spent, less 5_000 + 30_000 + 15_000 refunded.
    // A payee's share is of what payees were paid, not of the categories'
    // spending: netted by payee the two sums differ, and the shares add up.
    expect(net.data.top_payees).toEqual([
      { payee_id: "fairprice", payee_name: "FairPrice", amount: 250_000, share: 250_000 / 380_000 },
      { payee_id: null, payee_name: "Unknown", amount: 130_000, share: 130_000 / 380_000 },
    ]);
  });

  // The period detail's tabs follow the same rule: a refund is not income by
  // payee or by category, and it comes off the category it is filed under.
  test("income-vs-spending-groups keeps refunds out of income and nets them by category", async () => {
    const harness = await nativeHarness();
    harnesses.push(harness);
    await seedRefundLedger(harness);

    const bySign = await get(harness, "income-vs-spending-groups");
    expect([bySign.data.income, bySign.data.spending]).toEqual([2_625_000, 480_000]);

    const net = await get(harness, "income-vs-spending-groups", "&net_refunds=true");
    expect([net.data.income, net.data.spending, net.data.net]).toEqual([2_525_000, 380_000, 2_145_000]);
    // Acme paid 2_000_000 with no category and 500_000 under Inflow. The
    // split's 25_000 line has no payee. FairPrice only refunded, so it is gone.
    expect(net.data.income_by_payee.map((row: any) => [row.payee_name, row.amount, row.transaction_count, row.category_name])).toEqual([
      ["Acme Corp", 2_500_000, 2, "Multiple categories"],
      ["No payee", 25_000, 1, "Uncategorised"],
    ]);
    expect(net.data.income_by_payee[0].share).toBe(2_500_000 / 2_525_000);
    expect(net.data.income_by_category.map((row: any) => [row.category_id, row.amount, row.transaction_count])).toEqual([
      ["uncategorised", 2_025_000, 2],
      ["rta", 500_000, 1],
    ]);
    // Groceries: 300_000 spent, 50_000 and the split's 15_000 refunded.
    expect(net.data.spending_by_category.map((row: any) => [row.category_id, row.amount, row.transaction_count])).toEqual([
      ["groceries", 235_000, 3],
      ["dining", 150_000, 1],
      ["hidden-fees", 15_000, 2],
      ["uncategorised", 10_000, 1],
      ["gifts", -30_000, 1],
    ]);
    expect(net.data.spending_by_category[0].share).toBe(235_000 / 410_000);
    expect(net.data.spending_by_category[4].share).toBe(0);
    // A client lists a category's lines by sign unless it has refunds, so
    // each row says how many. Uncategorised inflows are income, never refunds.
    expect(net.data.spending_by_category.map((row: any) => row.refund_count)).toEqual([2, 0, 1, 0, 1]);
    expect(bySign.data.spending_by_category.map((row: any) => row.refund_count)).toEqual([0, 0, 0, 0]);
  });

  // An app talking to a server from before the option gets figures by sign
  // and no word of it, so the report says which rule it used.
  test("income-vs-spending says whether refunds were netted", async () => {
    const harness = await nativeHarness();
    harnesses.push(harness);
    await seedRefundLedger(harness);
    expect((await get(harness, "income-vs-spending")).data.net_refunds).toBe(false);
    expect((await get(harness, "income-vs-spending", "&net_refunds=true")).data.net_refunds).toBe(true);
  });

  // Salary and Other income live in the starter Income group. They are
  // categorised inflows, and a grocery refund is too, but only the refund
  // comes off spending. Pay stays income, and out of the spending breakdown.
  test("starter Income categories stay income when refunds are netted", async () => {
    const harness = await nativeHarness();
    harnesses.push(harness);
    const { repo } = harness;
    await repo.upsertPayee(PLAN, { id: "to-cash", name: "Transfer : Cash", transfer_account_id: "cash" });
    await repo.upsertAccount(PLAN, { id: "cash", name: "Cash", transfer_payee_id: "to-cash" });
    await repo.upsertCategoryGroup(PLAN, { id: "income", name: "Income" });
    await repo.upsertCategoryGroup(PLAN, { id: "everyday", name: "Everyday" });
    await repo.upsertCategoryGroup(PLAN, { id: "internal", name: "Internal Master Category" });
    await repo.upsertCategory(PLAN, { id: "salary", category_group_id: "income", name: "Salary" });
    await repo.upsertCategory(PLAN, { id: "other-income", category_group_id: "income", name: "Other income" });
    await repo.upsertCategory(PLAN, { id: "groceries", category_group_id: "everyday", name: "Groceries" });
    await repo.upsertCategory(PLAN, { id: "rta", category_group_id: "internal", name: "Inflow: Ready to Assign" });
    await repo.upsertPayee(PLAN, { id: "acme", name: "Acme Corp" });
    await repo.upsertPayee(PLAN, { id: "fairprice", name: "FairPrice" });

    const add = (id: string, date: string, amount: number, extra: object = {}) =>
      repo.createTransaction(PLAN, { id, account_id: "cash", date, amount, ...extra });
    await add("salary", "2026-06-01", 2_000_000, { payee_id: "acme", category_id: "salary" });
    await add("other", "2026-06-02", 100_000, { category_id: "other-income" });
    await add("rta", "2026-06-03", 500_000, { payee_id: "acme", category_id: "rta" });
    await add("groceries", "2026-06-04", -300_000, { payee_id: "fairprice", category_id: "groceries" });
    await add("refund-groceries", "2026-06-05", 50_000, { payee_id: "fairprice", category_id: "groceries" });

    const net = await get(harness, "income-vs-spending", "&net_refunds=true");
    expect(net.data.periods).toEqual([
      { period: "2026-06", income: 2_600_000, spending: 250_000, net: 2_350_000, cumulative_net: 2_350_000 },
    ]);

    const breakdown = await get(harness, "spending-breakdown", "&net_refunds=true");
    expect(breakdown.data.total).toBe(250_000);
    expect(breakdown.data.groups.map((row: any) => [row.category_id, row.amount])).toEqual([
      ["groceries", 250_000],
    ]);
  });
});
