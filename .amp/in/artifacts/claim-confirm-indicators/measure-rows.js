(() => {
  const textBox = (e) => { const tn = [...e.childNodes].find((n) => n.nodeType === 3); const r = document.createRange(); r.selectNodeContents(tn); return r.getBoundingClientRect(); };
  const r1 = (n) => Math.round(n * 10) / 10;
  const rows = [...document.querySelectorAll('tr.register-row-idle')].slice(0, 9);
  return JSON.stringify(rows.map((r) => {
    const rb = r.getBoundingClientRect();
    const bottom = (e) => (e && e.getClientRects().length ? r1(textBox(e).bottom - rb.top) : null);
    const amountCell = [...r.querySelectorAll('td.num')].find((td) => td.textContent.trim());
    const claim = r.querySelector('.claim-mark');
    const cb = claim?.getBoundingClientRect();
    const ab = textBox(amountCell);
    return {
      payee: r.querySelector('.register-payee-name').textContent,
      rowH: r1(rb.height),
      payeeBottom: bottom(r.querySelector('.register-payee-name')),
      memoBottom: bottom(r.querySelector('.register-memo-text')),
      amountBottom: r1(ab.bottom - rb.top),
      amount: amountCell.innerText.replace(/\s+/g, ' '),
      claim: claim ? claim.getAttribute('aria-label') : null,
      claimCentreVsAmount: cb ? r1((cb.top + cb.bottom) / 2 - (ab.top + ab.bottom) / 2) : null,
      estimate: r.querySelector('.estimate-mark')?.getAttribute('aria-label') ?? null,
      wash: ['register-row-unapproved', 'register-row-to-confirm', 'register-row-to-claim'].filter((c) => r.classList.contains(c)),
      amountCellW: Math.round(amountCell.getBoundingClientRect().width),
    };
  }));
})()
