(() => {
  const r1 = (n) => Math.round(n * 10) / 10;
  const open = () => {
    const row = [...document.querySelectorAll('tr.register-row-idle')].find((r) => r.textContent.includes('Taxi'));
    row.querySelector('td:nth-child(4)').dispatchEvent(new MouseEvent('dblclick', { bubbles: true }));
  };
  if (!document.querySelector('tr.register-compose-row')) open();
  return new Promise((resolve) => setTimeout(() => {
    const e = document.querySelector('tr.register-compose-row');
    const eb = e.getBoundingClientRect();
    const cell = e.querySelector('td:nth-child(2)');
    const box = (el) => { if (!el) return null; const b = el.getBoundingClientRect(); return { left: r1(b.left), right: r1(b.right), top: r1(b.top - eb.top), h: r1(b.height) }; };
    const fields = [...e.querySelectorAll('input:not([type=checkbox]):not([type=hidden]), select, button')].filter((f) => f.getClientRects().length);
    resolve(JSON.stringify({
      width: innerWidth, scrollWidth: document.documentElement.scrollWidth,
      editor: { left: r1(eb.left), right: r1(eb.right) },
      dateLabel: getComputedStyle(cell, '::before').content,
      date: box(cell.querySelector('input')),
      repeat: box(cell.querySelector('select.register-row-repeat')),
      repeatValue: cell.querySelector('select.register-row-repeat')?.selectedOptions[0]?.textContent ?? null,
      fieldsLeftmost: r1(Math.min(...fields.map((f) => f.getBoundingClientRect().left))),
      fieldsRightmost: r1(Math.max(...fields.map((f) => f.getBoundingClientRect().right))),
    }));
  }, 400));
})()
