import { Note } from './Notes';
import { clock, samePoint } from './Timeline';

export interface MarkGroup {
  id: string;
  title: string;
  count: number;
}

export function noteGroups(rows: Note[], current: string): MarkGroup[] {
  const groups = new Map<string, MarkGroup>();
  for (const row of rows) {
    const book = row.item;
    const group = groups.get(book.item_id);
    if (group) group.count++;
    else groups.set(book.item_id, { id: book.item_id, title: book.title || '未命名书籍', count: 1 });
  }
  return Array.from(groups.values()).sort((a, b) => Number(b.id === current) - Number(a.id === current) ||
    a.title.localeCompare(b.title) || a.id.localeCompare(b.id));
}

export function noteOrder(a: Note, b: Note): number {
  return a.item.title.localeCompare(b.item.title) || a.item.item_id.localeCompare(b.item.item_id) ||
    a.position.book_ms - b.position.book_ms;
}

export function selectionCurrent(chosen: Note[], all: Note[]): boolean {
  const rows = new Map<string, Note>();
  for (const row of all) rows.set(row.local, row);
  for (const note of chosen) {
    const row = rows.get(note.local);
    if (!row || row.item.item_id !== note.item.item_id || row.item.title !== note.item.title ||
      row.desired !== note.desired || row.desired === null || row.chapter !== note.chapter ||
      !samePoint(row.position, note.position)) return false;
  }
  return chosen.length > 0;
}

export function renderExcerpts(chosen: Note[]): string {
  const groups = new Map<string, Note[]>();
  let total = 0;
  for (const row of chosen) {
    if (row.desired === null) continue;
    const list = groups.get(row.item.item_id) ?? [];
    if (!list.length) groups.set(row.item.item_id, list);
    list.push(row);
    total++;
  }
  if (!total) throw new Error('没有可导出的笔记');
  const lines = ['Audnext 听书笔记', '共 ' + groups.size + ' 本书，' + total + ' 条记录'];
  for (const group of Array.from(groups.values()).sort((a, b) => noteOrder(a[0], b[0]))) {
    lines.push('', '《' + (group[0].item.title || '未命名书籍') + '》');
    for (const row of group.sort((a, b) => a.position.book_ms - b.position.book_ms)) {
      const text = (row.desired ?? '').trim();
      const chapter = row.chapter?.trim();
      lines.push('', '[' + clock(row.position.book_ms) + ']' +
        (chapter && !text.startsWith(chapter) ? '  ' + chapter : ''), text);
    }
  }
  return lines.join('\n') + '\n';
}
