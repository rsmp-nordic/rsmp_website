document.querySelectorAll('[data-nightly-count]').forEach(function (count) {
  count.textContent = Number(count.value).toLocaleString('en');
});

document.querySelectorAll('[data-traffic-statistics]').forEach(function (section) {
  const controls = section.querySelector('.traffic-controls');
  const panels = section.querySelectorAll('[data-role]');
  const numbers = new Intl.NumberFormat('en');
  const units = ['B', 'kB', 'MB', 'GB', 'TB'];
  let sortColumn = 0;
  let ascending = true;

  function formatBytes(bytes) {
    let unit = 0;
    while (bytes >= 1000 && unit < units.length - 1) {
      bytes /= 1000;
      unit++;
    }
    return numbers.format(Math.floor(bytes)) + units[unit];
  }

  function cellValue(cell, metric) {
    const count = Number(cell.dataset.count);
    if (metric === 'count') return count;
    const bytes = Number(cell.dataset.bytes);
    if (metric === 'payload') return bytes;
    return count ? bytes / count : null;
  }

  function sortTable(table, metric) {
    Array.from(table.tHead.rows[0].cells).forEach(function (header, column) {
      const active = column === sortColumn;
      if (active) header.setAttribute('aria-sort', ascending ? 'ascending' : 'descending');
      else header.removeAttribute('aria-sort');
      header.querySelector('.traffic-sort-icon').textContent = active ? (ascending ? ' ↑' : ' ↓') : ' ↕';
    });

    const body = table.tBodies[0];
    const rows = Array.from(body.rows).sort(function (a, b) {
      const byName = a.cells[0].textContent.localeCompare(b.cells[0].textContent, 'en');
      if (sortColumn === 0) return ascending ? byName : -byName;
      const left = cellValue(a.cells[sortColumn], metric);
      const right = cellValue(b.cells[sortColumn], metric);
      if (left === right) return byName;
      if (left === null) return 1;
      if (right === null) return -1;
      return ascending ? left - right : right - left;
    });
    rows.forEach(function (row) { body.appendChild(row); });
  }

  section.querySelectorAll('thead th').forEach(function (header) {
    const button = document.createElement('button');
    button.type = 'button';
    button.textContent = header.textContent;
    const icon = document.createElement('span');
    icon.className = 'traffic-sort-icon';
    icon.setAttribute('aria-hidden', 'true');
    button.appendChild(icon);
    header.replaceChildren(button);
    button.addEventListener('click', function () {
      const column = header.cellIndex;
      ascending = column === sortColumn ? !ascending : column === 0;
      sortColumn = column;
      render();
    });
  });

  function render() {
    const role = controls.querySelector('[name="traffic-role"]:checked').value;
    const metric = controls.querySelector('[name="traffic-metric"]:checked').value;
    panels.forEach(function (panel) {
      panel.hidden = panel.dataset.role !== role;
      if (panel.hidden) return;
      const table = panel.querySelector('table');
      if (!table) return;
      table.querySelectorAll('td[data-count]').forEach(function (cell) {
        const value = cellValue(cell, metric);
        if (value === null) cell.textContent = '—';
        else cell.textContent = metric === 'count' ? numbers.format(value) : formatBytes(value);
      });
      sortTable(table, metric);
    });
  }

  controls.addEventListener('change', render);
  controls.hidden = false;
  render();
});
