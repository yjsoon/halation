(() => {
  const r1 = (n) => Math.round(n * 10) / 10;
  const rows = [...document.querySelectorAll('tr.register-row-idle')].slice(0, 9);
  return JSON.stringify({ width: innerWidth, dpr: devicePixelRatio, scrollWidth: document.documentElement.scrollWidth, rows: rows.map((r) => {
    const rb = r.getBoundingClientRect();
    const box = r.querySelector('.register-select input');
    const bb = box?.getBoundingClientRect();
    const cs = getComputedStyle(r);
    const bar = /inset/.test(cs.boxShadow) ? 3 : 0;
    const st = r.querySelector('td.register-status');
    const sb = (st?.querySelector('button, input, span') ?? st)?.getBoundingClientRect();
    return {
      payee: r.querySelector('.register-payee-name').textContent,
      bar,
      rowLeft: r1(rb.left), rowRight: r1(rb.right),
      checkboxLeft: bb ? r1(bb.left) : null, checkboxW: bb ? r1(bb.width) : null,
      gapBarToCheckbox: bb ? r1(bb.left - rb.left - bar) : null,
      gapStatusToRowRight: sb ? r1(rb.right - sb.right) : null,
      padding: cs.padding,
    };
  }) });
})()
