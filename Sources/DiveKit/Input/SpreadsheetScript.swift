/// The one script Hover runs in Numbers and Excel. It never changes: what to do comes in as JSON on standard input, so
/// nothing Holo or a sheet says is ever run as code.
enum SpreadsheetScript {
    static let source = #"""
        ObjC.import('Foundation');
        function run() {
            const data = $.NSFileHandle.fileHandleWithStandardInput.readDataToEndOfFile;
            const q = JSON.parse($.NSString.alloc.initWithDataEncoding(data, $.NSUTF8StringEncoding).js);
            try {
                const book = q.app === 'com.microsoft.Excel' ? excel(q) : numbers(q);
                if (q.at && ['id', 'sheet', 'table'].some(k => q.at[k] !== book.at[k])) throw new Error('changed');
                return JSON.stringify(Object.assign({ at: book.at, rows: book.rows, columns: book.columns }, book[q.do]()));
            } catch (e) {
                return JSON.stringify({ error: String(e.message || e), code: e.errorNumber || 0 });
            }
        }
        const two = n => String(n).padStart(2, '0');
        function plain(v) {
            if (v === undefined || v === null) return null;
            if (v instanceof Date) {
                const day = v.getFullYear() + '-' + two(v.getMonth() + 1) + '-' + two(v.getDate());
                return v.getHours() || v.getMinutes() ? day + ' ' + two(v.getHours()) + ':' + two(v.getMinutes()) : day;
            }
            return typeof v === 'object' ? String(v) : v;
        }
        function letters(n) { let s = ''; for (; n > 0; n = Math.floor((n - 1) / 26)) s = String.fromCharCode(65 + (n - 1) % 26) + s; return s; }
        const name = b => letters(b[1]) + b[0] + ':' + letters(b[3]) + b[2];
        const isFormula = f => typeof f === 'string' && f.startsWith('=');
        /** The part of what was asked that exists and fits one answer, and whether rows or columns are left out. */
        function clip(q, rows, columns) {
            const w = q.box || [1, 1, rows, columns], r = Math.min(w[2], rows), c = Math.min(w[3], columns);
            const b = [w[0], w[1], Math.min(r, w[0] + q.maxRows - 1), Math.min(c, w[1] + q.maxColumns - 1)];
            return { box: b, moreRows: b[2] < r, moreColumns: b[3] < c, empty: b[0] > rows || b[1] > columns };
        }
        /** Around the cells to write. */
        function around(cells) {
            const r = cells.map(c => c.r), c = cells.map(x => x.c);
            return [Math.min(...r), Math.min(...c), Math.max(...r), Math.max(...c)];
        }
        /** What the cells to write hold now, by address: only the filled ones. */
        function held(q, look) {
            const now = look(around(q.cells)), out = {};
            for (const c of q.cells) { const x = now[c.a]; if (x) out[c.a] = x.f || String(x.v ?? ''); }
            return out;
        }
        function guard(q, look) {
            const now = held(q, look);
            for (const c of q.cells) if ((now[c.a] || '') !== (q.expect[c.a] || '')) throw new Error('changed');
        }
        const list = now => Object.entries(now).map(([a, x]) => ({ a, v: x.v, f: x.f }));

        function numbers(q) {
            const app = Application(q.app);
            // Numbers does not always list the document in front first: its window on the screen tells.
            const ids = app.windows.id(), front = q.windows.find(n => ids.includes(n));
            const shown = front === undefined ? null : app.windows[ids.indexOf(front)].document();
            if (!shown) throw new Error('empty');
            const doc = app.documents.byId(shown.id()), sheet = doc.activeSheet, names = sheet.tables.name();
            if (!names.length) throw new Error('empty');
            const i = q.table ? names.indexOf(q.table) : names.findIndex((_, k) => { try { return !!sheet.tables[k].selectionRange(); } catch (e) { return false; } });
            if (q.table && i < 0) throw new Error('table:' + names.join(', '));
            const t = sheet.tables[Math.max(0, i)];
            const look = b => {
                const rows = t.rowCount(), columns = t.columnCount(), out = {};
                if (b[0] > rows || b[1] > columns) return out;
                const c = t.ranges[name([b[0], b[1], Math.min(b[2], rows), Math.min(b[3], columns)])].cells;
                const a = c.name(), v = c.value(), f = c.formula();
                a.forEach((x, k) => { if (v[k] !== null || f[k]) out[x] = { v: plain(v[k]), f: f[k] || null }; });
                return out;
            };
            const rows = t.rowCount(), columns = t.columnCount();
            return {
                // The name of a document that was never saved changes by itself.
                at: { id: doc.id(), document: doc.name(), sheet: sheet.name(), table: t.name() }, rows, columns,
                read() {
                    const c = clip(q, rows, columns);
                    return Object.assign(c, { cells: c.empty ? [] : list(look(c.box)), tables: names });
                },
                peek() { return { held: held(q, look) }; },
                write() {
                    guard(q, look);
                    const b = around(q.cells);
                    if (b[2] > rows) t.rowCount = b[2];
                    if (b[3] > columns) t.columnCount = b[3];
                    for (const c of q.cells) {
                        const cell = t.cells[c.a];
                        if (c.text) cell.format = 'text';
                        cell.value = c.v;
                    }
                    return { cells: list(look(b)) };
                },
                format() {
                    const g = t.ranges[name(q.box)];
                    if (q.format) g.format = { number: 'number', currency: 'currency', percent: 'percent', date: 'date and time', text: 'text', automatic: 'automatic' }[q.format];
                    if (q.fill) g.backgroundColor = q.fill.map(x => x * 257);
                    if (q.color) g.textColor = q.color.map(x => x * 257);
                    if (q.align) g.alignment = q.align;
                    return {};
                },
                sort() {
                    t.sort({ by: t.columns[q.column - 1], direction: q.descending ? 'descending' : 'ascending' });
                    return {};
                },
            };
        }

        function excel(q) {
            const app = Application(q.app);
            if (!app.workbooks.length) throw new Error('empty');
            const sheet = app.activeSheet, one = a => sheet.ranges[a];
            const used = sheet.usedRange.getAddress().replace(/\$/g, '').split(':').pop().match(/^([A-Z]+)(\d+)$/);
            const columns = [...used[1]].reduce((n, l) => n * 26 + l.charCodeAt(0) - 64, 0), rows = Number(used[2]);
            const look = b => {
                const g = one(name(b)), alone = b[0] === b[2] && b[1] === b[3], out = {};
                const v = alone ? [[g.value()]] : g.value(), f = alone ? [[g.formula()]] : g.formula();
                f.forEach((line, r) => line.forEach((x, c) => {
                    if (x === '' || x === null || x === undefined) return;
                    const a = letters(b[1] + c) + (b[0] + r);
                    out[a] = { v: isFormula(x) && v[r][c] === null ? one(a).stringValue() : plain(v[r][c]), f: isFormula(x) ? x : null };
                }));
                return out;
            };
            return {
                at: { id: app.activeWorkbook.fullName(), document: app.activeWorkbook.name(), sheet: sheet.name(), table: '' }, rows, columns,
                read() {
                    const c = clip(q, rows, columns);
                    return Object.assign(c, { cells: c.empty ? [] : list(look(c.box)) });
                },
                peek() { return { held: held(q, look) }; },
                write() {
                    guard(q, look);
                    const b = around(q.cells), width = b[3] - b[1] + 1, height = b[2] - b[0] + 1;
                    if (q.cells.length > 1 && q.cells.length === width * height && !q.cells.some(c => c.text)) {
                        // In one go. The cells come row by row.
                        one(name(b)).formula = Array.from({ length: height }, (_, r) => q.cells.slice(r * width, (r + 1) * width).map(c => c.v));
                    } else {
                        for (const c of q.cells) {
                            const cell = one(c.a);
                            if (c.text) cell.numberFormat = '@';
                            if (isFormula(c.v)) cell.formula = c.v; else cell.value = c.v;
                        }
                    }
                    return { cells: list(look(b)) };
                },
                format() {
                    const g = one(name(q.box));
                    if (q.format) g.numberFormat = { number: '#,##0.00', currency: '#,##0.00 "' + q.currency + '"', percent: '0.00%', date: 'yyyy-mm-dd', text: '@', automatic: 'General' }[q.format];
                    if (q.fill) g.interiorObject.color = q.fill;
                    if (q.color) g.fontObject.color = q.color;
                    if (q.align) g.horizontalAlignment = 'horizontal align ' + q.align;
                    return {};
                },
                sort() {
                    const g = one(letters(q.column) + q.row).currentRegion;
                    g.sort({ key1: one(letters(q.column) + q.row), order1: q.descending ? 'sort descending' : 'sort ascending', header: q.header ? 'header yes' : 'header no' });
                    return { sorted: g.getAddress().replace(/\$/g, '') };
                },
            };
        }
        """#
}
