(() => {
  const r1 = (n) => Math.round(n * 10) / 10;
  const box = (sel) => { const e = document.querySelector(sel); if (!e || !e.getClientRects().length) return null; const b = e.getBoundingClientRect(); return { left: r1(b.left), right: r1(b.right), h: r1(b.height) }; };
  const rows = [...document.querySelectorAll('tr.register-row-idle')];
  const washed = rows.find((r) => /inset/.test(getComputedStyle(r).boxShadow));
  const cb = washed.querySelector('.register-select input').getBoundingClientRect();
  const st = washed.querySelector('td.register-status');
  const sb = (st.querySelector('button, input, span') ?? st).getBoundingClientRect();
  const rb = washed.getBoundingClientRect();
  return JSON.stringify({
    width: innerWidth, scrollWidth: document.documentElement.scrollWidth,
    filterBar: box('.filter-bar'), filterToggle: box('.filter-toggle'), firstPill: box('.register-follow-ups > button'), search: box('.search-input'),
    card: { left: r1(rb.left), right: r1(rb.right) }, checkboxLeft: r1(cb.left), barToCheckbox: r1(cb.left - rb.left - 3), statusRight: r1(sb.right),
  });
})()
