import { Note } from '../core/Notes';
import { renderExcerpts, selectionCurrent } from '../core/Excerpts';
import { dateKey } from '../core/History';
import { clock } from '../core/Timeline';
import { explain } from '../core/Site';
import { Books } from '../model/Books';
import { r } from '../model/Reader';
import { exportText } from '../platform/Documents';
import { caption } from './Theme';
import { link } from './Common';
import { ReaderSheet } from './Drawer';
import { IndexSource } from './Chapters';

@ComponentV2
export struct NoteExport {
  @Param @Require data: Books;
  @Param @Require notes: Note[];
  @Local selected: Set<string> = new Set();
  @Local busy: boolean = false;
  @Local issue: string = '';
  private source = new IndexSource();
  private alive = false;

  aboutToAppear(): void {
    this.alive = true;
    this.selected = new Set(this.notes.map((v: Note) => v.local));
    this.reload();
  }

  aboutToDisappear(): void { this.alive = false; }

  @Monitor('notes')
  reload(): void {
    this.source.reset(this.notes.map((_v: Note, i: number) => i));
  }

  @Computed
  get chosen(): Note[] {
    return this.notes.filter((v: Note) => this.selected.has(v.local));
  }

  private pick(row: Note, included: boolean): void {
    if (this.busy) return;
    if (included) this.selected.add(row.local);
    else this.selected.delete(row.local);
  }

  private async save(): Promise<void> {
    if (this.busy || !r.context || !this.chosen.length) return;
    const entries = this.chosen.slice();
    this.busy = true;
    this.issue = '';
    let changed = -1;
    const active = (): boolean => {
      if (!this.alive || r.books !== this.data || r.panel !== 'exportNotes') return false;
      if (changed !== this.data.marksSignal) {
        if (!selectionCurrent(entries, this.data.notes.list())) throw new Error('所选内容已变化，请重新选择');
        changed = this.data.marksSignal;
      }
      return true;
    };
    try {
      const file = 'Audnext-听书笔记-' + dateKey(new Date()) + '.txt';
      const saved = await exportText(r.context, file, renderExcerpts(entries), active);
      if (saved && this.alive && r.books === this.data && r.panel === 'exportNotes') {
        r.panel = '';
        r.message('已导出 ' + entries.length + ' 条笔记');
      }
    } catch (e) {
      this.issue = explain(e as Error);
    } finally {
      this.busy = false;
    }
  }

  @Builder
  row(note: Note) {
    Row({ space: 12 }) {
      Checkbox().select(this.selected.has(note.local)).selectedColor(r.p.primary).enabled(!this.busy)
        .accessibilityText('选择笔记 ' + note.item.title)
        .onChange((value: boolean) => this.pick(note, value))
      Column({ space: 5 }) {
        Text(note.desired ?? '').fontSize(15).fontColor(r.p.ink).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(note.item.title + ' · ' + clock(note.position.book_ms))
          .fontSize(13).fontColor(r.p.muted).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      }.layoutWeight(1).alignItems(HorizontalAlign.Start).onClick(() => this.pick(note, !this.selected.has(note.local)))
    }.width('100%').constraintSize({ minHeight: 60 }).padding({ top: 9, bottom: 9 })
  }

  build() {
    ReaderSheet({ title: '导出听书笔记', scroll: false, dismiss: () => { if (!this.busy) r.panel = ''; } }) {
      Column() {
        caption({ text: '导出明文笔记，请妥善保管。', color: r.p.muted })
        Row() {
          Text('已选 ' + this.chosen.length + ' / ' + this.notes.length + ' 条').fontColor(r.p.ink).fontSize(15).layoutWeight(1)
          link({ label: this.chosen.length === this.notes.length ? '取消全选' : '全选', tap: () => {
            if (this.busy) return;
            this.selected = this.chosen.length === this.notes.length ? new Set<string>() :
              new Set(this.notes.map((v: Note) => v.local));
          } })
        }.width('100%')
        List() {
          LazyForEach(this.source, (i: number) => {
            ListItem() { this.row(this.notes[i]) }
          }, (i: number) => this.notes[i].local + '/' + this.notes[i].updated)
        }.width('100%').layoutWeight(1).cachedCount(3)
        if (this.issue) { Text(this.issue).fontSize(14).fontColor(r.p.danger) }
        Button(this.busy ? '正在保存' : '选择保存位置').height(46).width('100%')
          .enabled(this.chosen.length > 0 && !this.busy).backgroundColor(r.p.primary).fontColor(r.p.onPrimary)
          .margin({ top: 10 }).onClick(() => this.save())
      }.alignItems(HorizontalAlign.Start).width('100%').height(Math.max(208, Math.min(r.height - 96 - r.top, r.height * 0.72)))
        .padding({ left: 19, right: 19, bottom: r.bottom + 15 })
    }
  }
}
