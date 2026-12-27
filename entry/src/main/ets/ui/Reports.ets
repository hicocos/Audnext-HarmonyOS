import { timeZone } from '../model/Books';
import { calendar, DailyBook, dailyWindow, dateBefore, dateKey, elapsed, Heard, localDate, pad } from '../core/History';
import { Listening, ListeningRow, params } from '../core/Library';
import { ApiError, explain } from '../core/Site';
import { unavailable } from '../core/Orders';
import { SleepHistory } from './Sleep';
import { clock } from '../core/Timeline';
import { r, Route } from '../model/Reader';
import { action, alpha, caption, Glass } from './Theme';
import { backTitle, BookRow, failure, header, hint, link, loading, navRow, progressLine, reach, section, Segments } from './Common';
import { ConfirmSheet, option, ReaderSheet } from './Drawer';

const weeks = ['一', '二', '三', '四', '五', '六', '日'];

function dayLabel(value: string): string {
  const d = localDate(value);
  return (d.getMonth() + 1) + ' 月 ' + d.getDate() + ' 日 · 周' + weeks[(d.getDay() + 6) % 7];
}

function localStats(days: number, today: string): Listening {
  const values = new Map<string, number>();
  const books = new Map<string, ListeningRow>();
  const journal = r.journal!;
  for (const v of journal.days()) values.set(v.day, v.ms);
  let total = 0;
  let previous = 0;
  const series: ListeningRow[] = [];
  for (let i = days - 1; i >= 0; i--) {
    const key = dateBefore(today, i);
    const amount = values.get(key) ?? 0;
    total += amount;
    previous += values.get(dateBefore(today, i + days)) ?? 0;
    const rows = amount ? journal.day(key) : [];
    series.push({ listened_ms: amount, books: rows.length, label: key.slice(5).replace('-', '/') });
    if (amount) {
      for (const item of rows) {
        const id = item.book.item_id;
        books.set(id, { title: item.book.title, item_id: id, listened_ms: (books.get(id)?.listened_ms ?? 0) + item.ms });
      }
    }
  }
  return { totals: { listened_ms: total, books: books.size }, previous: { listened_ms: previous },
    series: series, top: Array.from(books.values()).sort((a: ListeningRow, b: ListeningRow) => b.listened_ms - a.listened_ms).slice(0, 10),
    days: days, start_date: dateBefore(today, days - 1) };
}

@ComponentV2
export struct ReportsPage {
  @Param @Require route: Route;
  @Param signal: number = 0;
  @Local tab: number = 1;
  @Local range: number = 7;
  @Local stats?: Listening;
  @Local days: Heard[] = [];
  @Local ms: Map<string, number> = new Map();
  @Local today: string = dateKey(new Date());
  @Local picked: string = dateKey(new Date());
  @Local current: string = dateKey(new Date());
  @Local earliest: string = dateKey(new Date());
  private synced?: Listening;
  private period = '';
  @Local details: DailyBook[] = [];
  @Local local: boolean = false;
  @Local busy: boolean = false;
  @Local issue: string = '';
  @Local goal: number = 0;
  @Local label: string = '';
  @Local mode: number = 0;
  @Local clearing: string = '';
  private ticket = 0;
  private timer = -1;

  aboutToAppear(): void {
    this.goal = r.books?.dailyGoal ?? 0;
    if (this.route.name !== 'stats') this.range = 30;
    if (this.route.name === 'calendar') {
      this.current = this.route.arg || this.today;
      if (!r.connected) this.mode = 1;
    }
    this.load();
    this.timer = setInterval(() => {
      if (!r.visible || this.route.key !== r.routes[r.routes.length - 1]?.key || this.busy || r.panel) return;
      this.load();
    }, 60000);
  }

  aboutToDisappear(): void {
    clearInterval(this.timer);
    this.ticket++;
  }

  @Computed
  get reportKey(): string { return r.foregroundId + '/' + r.connected; }

  @Monitor('signal', 'reportKey')
  changed(): void {
    if (!this.busy && !r.panel && this.route.key === r.routes[r.routes.length - 1]?.key) this.load();
  }

  private async load(reset: boolean = false): Promise<void> {
    const client = r.client;
    if (!client) return;
    const id = ++this.ticket;
    if (reset) {
      this.stats = undefined;
      this.label = '';
    }
    this.issue = '';
    this.busy = true;
    const current = dateKey(new Date());
    const zone = timeZone();
    const period = [current, zone, this.range].join('/');
    try {
      if (this.mode === 1 || !r.connected) {
        this.stats = localStats(this.range, current);
        this.local = true;
        if (this.mode !== 1) this.issue = '网络未连接，当前显示本机记录';
      } else {
        const data = await client.get<Listening>('me/listening' + params({ days: String(this.range), time_zone: zone }));
        if (id !== this.ticket || client !== r.client) return;
        if (!data.totals || !data.previous || !Array.isArray(data.series) || !Array.isArray(data.top) ||
          (data.days && data.days !== this.range)) throw new Error('站点返回的统计周期不匹配');
        if (this.range > 1) dailyWindow(data, current, zone, this.range);
        this.stats = data;
        this.synced = data;
        this.period = period;
        this.local = false;
      }
    } catch (e) {
      if (id !== this.ticket || client !== r.client) return;
      if (e instanceof ApiError && [401, 403].includes(e.status)) {
        this.stats = undefined;
        this.synced = undefined;
        this.issue = explain(e);
      } else if (this.synced && period === this.period && r.connected) {
        this.stats = this.synced;
        this.local = false;
        this.issue = '刷新失败，显示上次同步的足迹';
      } else if (unavailable(e as Error)) {
        this.local = true;
        this.stats = localStats(this.range, current);
        this.issue = '站点暂时无法连接，当前显示本机记录';
      } else {
        this.stats = undefined;
        this.issue = explain(e as Error);
      }
    } finally {
      if (id === this.ticket && r.client === client) {
        this.busy = false;
        if (this.route.name !== 'stats' && this.stats) this.gather(this.stats, current, zone);
      }
    }
  }

  private gather(data: Listening, current: string, zone: string): void {
    const dates = new Map<string, number>();
    const rows = dailyWindow(data, current, zone, this.range);
    const last = rows[rows.length - 1].day;
    if (this.current === this.today) this.current = last;
    if (this.picked === this.today || this.picked > last || this.picked < rows[rows.length - 7].day) this.picked = last;
    this.today = last;
    this.earliest = this.local ? last : rows[0].day;
    for (const row of rows) dates.set(row.day, row.ms);
    if (this.local) {
      for (const row of r.journal!.days()) {
        dates.set(row.day, row.ms);
        if (row.day < this.earliest) this.earliest = row.day;
      }
    }
    this.ms = dates;
    this.days = rows;
    this.selectDay(this.current);
  }

  private selectDay(key: string): void {
    const first = this.local ? this.earliest.slice(0, 7) + '-01' : this.earliest;
    this.current = key > this.today ? this.today : key < first ? first : key;
    this.details = this.local ? r.journal!.day(this.current) : [];
  }

  @Computed
  get count(): number {
    return this.local ? this.details.length : this.days.find((row: Heard) => row.day === this.current)?.books ?? 0;
  }

  @Computed
  get monthSummary(): string {
    const month = this.current.slice(0, 7);
    let ms = 0;
    let days = 0;
    this.ms.forEach((heard: number, day: string) => {
      if (day.startsWith(month) && heard > 0) {
        days++;
        ms += heard;
      }
    });
    return '本月 ' + days + ' 天 · ' + elapsed(ms);
  }

  private clearListening(): void {
    const journal = r.journal;
    if (!journal || !this.local || this.mode !== 1 || r.routes[r.routes.length - 1]?.key !== this.route.key) return;
    try {
      journal.clearListening(this.clearing || undefined);
      r.panel = '';
      this.load(true);
      r.books?.refreshToday(true);
      r.message('已清除所选足迹');
    } catch {
      r.message('未能清除本机统计，请稍后重试');
    }
  }

  private setGoal(minutes: number): void {
    this.goal = minutes;
    r.books?.setGoal(minutes);
    r.panel = '';
  }

  @Computed
  get highest(): number {
    return this.stats?.series.reduce((max: number, row: ListeningRow) => Math.max(max, row.listened_ms), 1) ?? 1;
  }

  @Computed
  get week(): Heard[] {
    return this.days.slice(-7);
  }

  @Computed
  get month(): string[] {
    const value = localDate(this.current);
    return calendar(value.getFullYear(), value.getMonth());
  }

  @Builder
  statistics() {
    Column({ space: 6 }) {
      caption({ text: this.local ? '实际收听时长 · 本机' : '实际收听时长', color: r.p.word })
      Text(clock(this.stats!.totals.listened_ms)).fontSize(34).fontWeight(700).fontColor(r.p.word)
      caption({ text: '共 ' + (this.stats!.totals.books ?? 0) + ' 本 · 上一周期 ' + clock(this.stats!.previous.listened_ms),
        color: r.p.word })
    }.width('100%').padding(18).alignItems(HorizontalAlign.Start)
      .attributeModifier(new Glass(r.p, 21, r.p.selected)).margin({ top: 15 })
    section({ title: '收听趋势', label: this.label, more: () => { this.label = ''; } })
    Row({ space: 4 }) {
      ForEach(this.stats!.series, (row: ListeningRow, i: number) => {
        Column() {
          Row().width('100%').height(Math.max(3, 136 * row.listened_ms / this.highest))
            .borderRadius(16).backgroundColor(row.listened_ms === 0 ? r.p.hairline : r.p.primary)
        }.height(136).layoutWeight(1).justifyContent(FlexAlign.End)
          .accessibilityText(row.label + ' 收听 ' + elapsed(row.listened_ms))
          .onClick(() => { this.label = (row.label ?? '') + ' · ' + clock(row.listened_ms); })
      }, (row: ListeningRow, i: number) => i + '/' + row.label + '/' + row.listened_ms)
    }.width('100%').height(136).alignItems(VerticalAlign.Bottom)
    Row() {
      caption({ text: this.stats!.series[0]?.label ?? '', color: r.p.muted, size: 13 })
      Blank()
      if (this.stats!.series.length > 1) {
        caption({ text: this.stats!.series[this.stats!.series.length - 1]?.label ?? '', color: r.p.muted, size: 13 })
      }
    }.width('100%').padding({ top: 6, bottom: 5 })
    section({ title: '听得最多' })
    if (!this.stats!.top.length) {
      hint({ title: '还没有收听记录' })
    } else {
      Column() {
        ForEach(this.stats!.top, (row: ListeningRow) => {
          navRow({ icon: $r('app.media.ic_headphones'), name: row.title ?? '有声书', detail: clock(row.listened_ms),
            arrow: !!row.item_id, tap: () => { if (row.item_id) r.go('detail', row.item_id); } })
        }, (row: ListeningRow, i: number) => i + '/' + row.item_id + '/' + row.listened_ms)
      }.width('100%').padding(5).borderRadius(18).backgroundColor(r.p.card)
    }
  }

  @Builder
  journal() {
    Column({ space: 7 }) {
      Row({ space: 10 }) {
        Column({ space: 5 }) {
          caption({ text: this.local ? '今日收听 · 本机' : '今日收听', color: r.p.word })
          Text(elapsed(this.ms.get(this.today) ?? 0)).fontSize(25).fontWeight(700).fontColor(r.p.word)
            .minFontSize(16).maxFontSize(25).maxLines(1)
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        Button(this.goal ? '目标 ' + this.goal + ' 分钟' : '设置目标').height(42).backgroundColor(r.p.surface)
          .fontColor(r.p.primary).fontSize(14).onClick(() => { r.panel = 'goal'; })
      }.width('100%')
      if (this.goal) {
        progressLine({ at: this.ms.get(this.today) ?? 0, total: this.goal * 60000, p: r.p })
        caption({ text: (this.ms.get(this.today) ?? 0) >= this.goal * 60000 ? '今天的目标已达成' :
          '还差 ' + elapsed(this.goal * 60000 - (this.ms.get(this.today) ?? 0)), color: r.p.word })
      }
    }.width('100%').padding(18).alignItems(HorizontalAlign.Start).attributeModifier(new Glass(r.p, 22, r.p.selected))
    if (r.rememberSleep && r.sleepRecord) {
      SleepHistory({ record: r.sleepRecord })
    }
    section({ title: '近 7 天', label: '收听日历', more: () => r.go('calendar', this.picked) })
    Column({ space: 12 }) {
      Text('共 ' + elapsed(this.week.reduce((sum: number, entry: Heard) => sum + entry.ms, 0)))
        .fontSize(18).fontWeight(700).fontColor(r.p.ink).width('100%')
      Row({ space: 8 }) {
        ForEach(this.week, (entry: Heard) => {
          Column({ space: 7 }) {
            Stack({ alignContent: Alignment.Bottom }) {
              Row().height(96).width(16).backgroundColor(alpha(r.p.primary, 0.09)).borderRadius(10)
              Row().width(16).height(Math.max(3, 96 * entry.ms / Math.max(1, this.goal * 60000,
                this.week.reduce((max: number, v: Heard) => Math.max(max, v.ms), 1))))
                .backgroundColor(entry.ms === 0 ? r.p.hairline : this.picked === entry.day ? r.p.primary : alpha(r.p.primary, 0.38)).borderRadius(10)
            }.height(96)
            Text(entry.day === this.today ? '今' : weeks[(localDate(entry.day).getDay() + 6) % 7]).fontSize(14)
              .fontColor(this.picked === entry.day ? r.p.primary : r.p.muted)
          }.layoutWeight(1).padding({ top: 9, bottom: 9 }).borderRadius(16)
            .backgroundColor(this.picked === entry.day ? r.p.selected : Color.Transparent)
            .accessibilityText(dayLabel(entry.day) + ' 收听 ' + elapsed(entry.ms))
            .onClick(() => { this.picked = entry.day; })
        }, (entry: Heard) => entry.day + '/' + entry.ms)
      }.width('100%')
      caption({ text: dayLabel(this.picked) + ' · ' + elapsed(this.ms.get(this.picked) ?? 0), color: r.p.primary })
    }.width('100%').padding(13).backgroundColor(r.p.card).borderRadius(22)
    section({ title: '近 30 天' })
    Column({ space: 7 }) {
      Text(this.days.filter((d: Heard) => d.ms > 0).length + ' 天有收听记录 · ' + (this.stats!.totals.books ?? 0) + ' 本')
        .fontSize(17).fontWeight(600).fontColor(r.p.ink)
      caption({ text: '累计 ' + elapsed(this.stats!.totals.listened_ms) + (this.goal ? ' · ' +
        this.days.filter((d: Heard) => d.ms >= this.goal * 60000).length + ' 天达到当前目标' : ''), color: r.p.muted })
    }.alignItems(HorizontalAlign.Start).width('100%').padding(17).backgroundColor(r.p.card).borderRadius(19)
    if (this.days.some((d: Heard) => d.ms > 0)) {
      section({ title: '每日记录' })
      ForEach(this.days.slice().reverse().filter((d: Heard) => d.ms > 0), (d: Heard) => {
        navRow({ icon: $r('app.media.ic_calendar_month'), name: dayLabel(d.day),
          detail: (d.books ?? 0) + ' 本 · ' + elapsed(d.ms), tap: () => r.go('calendar', d.day) })
      }, (d: Heard) => d.day + '/' + d.ms)
    }
  }

  private move(offset: number): void {
    const d = localDate(this.current);
    const target = new Date(d.getFullYear(), d.getMonth() + offset, 1);
    const month = dateKey(target).slice(0, 7);
    if (month > this.today.slice(0, 7) || month < this.earliest.slice(0, 7)) return;
    const length = new Date(target.getFullYear(), target.getMonth() + 1, 0).getDate();
    const key = month + '-' + pad(Math.min(d.getDate(), length));
    this.selectDay(key > this.today ? this.today : key);
  }

  @Builder
  cell(day: string) {
    if (day) {
      Column({ space: 4 }) {
        Text(String(Number(day.slice(-2)))).fontSize(15)
          .fontColor(day === this.current ? r.p.onPrimary : day === this.today ? r.p.primary : r.p.ink)
          .fontWeight(day === this.current || day === this.today ? 700 : 400)
        Row().width(6).height(6).borderRadius(3).backgroundColor((this.ms.get(day) ?? 0) === 0 ?
          Color.Transparent : day === this.current ? r.p.onPrimary : r.p.primary)
      }.layoutWeight(1).height(46).borderRadius(18).justifyContent(FlexAlign.Center)
        .backgroundColor(day === this.current ? r.p.primary :
          alpha(r.p.primary, Math.min(0.25, (this.ms.get(day) ?? 0) / 14400000)))
        .opacity(day > this.today || (!this.local && !this.ms.has(day)) ? 0.33 : 1)
        .enabled(day <= this.today && (this.local || this.ms.has(day)))
        .accessibilityText(dayLabel(day) + (day > this.today || (!this.local && !this.ms.has(day)) ? ' 不在统计范围' :
          this.ms.get(day) ? ' 收听 ' + elapsed(this.ms.get(day)!) : ' 没有记录')).onClick(() => this.selectDay(day))
    } else {
      Row().layoutWeight(1)
    }
  }

  @Builder
  monthGrid() {
    Column({ space: 9 }) {
      Row() {
        action({ icon: $r('app.media.ic_chevron_left'), label: '上个月',
          color: this.current.slice(0, 7) > this.earliest.slice(0, 7) ? r.p.ink : r.p.hairline,
          tap: () => this.move(-1) })
        Text(this.current.slice(0, 4) + ' 年 ' + Number(this.current.slice(5, 7)) + ' 月')
          .fontSize(18).fontColor(r.p.ink).fontWeight(600).layoutWeight(1).textAlign(TextAlign.Center)
        action({ icon: $r('app.media.ic_chevron_right'), label: '下个月', color: this.current.slice(0, 7) <
          this.today.slice(0, 7) ? r.p.ink : r.p.hairline, tap: () => this.move(1) })
      }.width('100%')
      Row() {
        ForEach(weeks, (w: string) => {
          Text(w).fontColor(r.p.muted).fontSize(14).textAlign(TextAlign.Center).layoutWeight(1)
        }, (w: string) => w)
      }.width('100%')
      ForEach(this.month.filter((_d: string, i: number) => i % 7 === 0), (_d: string, week: number) => {
        Row({ space: 3 }) {
          ForEach(this.month.slice(week * 7, week * 7 + 7), (day: string) => {
            this.cell(day)
          }, (day: string, i: number) => day || 'space' + i)
        }.width('100%')
      }, (_d: string, week: number) => this.current.slice(0, 7) + '/' + week)
      Divider().color(r.p.hairline)
      caption({ text: this.monthSummary, color: r.p.muted })
    }.width('100%').padding(11).backgroundColor(r.p.card).borderRadius(21).margin({ top: 13 })
    if (!this.local) {
      Text('站点足迹显示近 30 天。更早的日期可切换至本机记录。').fontSize(13).fontColor(r.p.muted)
        .margin({ top: 11, bottom: 7 })
    }
    section({ title: this.current === this.today ? '今天听过' :
      this.current === dateBefore(this.today, 1) ? '昨天听过' : dayLabel(this.current) + ' 听过' })
    if (this.ms.get(this.current)) {
      Text(this.count + ' 本 · 共 ' + elapsed(this.ms.get(this.current) ?? 0))
        .fontColor(r.p.primary).fontWeight(600).fontSize(16).width('100%')
        .padding(16).backgroundColor(r.p.card).borderRadius(18)
    } else {
      caption({ text: '这一天没有收听记录', color: r.p.muted })
    }
    if (this.details.length) {
      section({ title: '本机收听详情' })
      ForEach(this.details, (v: DailyBook) => {
        BookRow({ book: v.book, subtitle: '实际收听 ' + clock(v.ms), open: () => r.go('activity', v.book.item_id, v.book.title) })
      }, (v: DailyBook) => v.book.item_id + '/' + v.at)
    }
  }

  @Builder
  topBar() {
    if (this.route.name === 'journal') {
      Row() {
        backTitle({ title: '收听足迹' })
        action({ icon: $r('app.media.ic_refresh'), label: '刷新足迹', color: r.p.ink, tap: () => this.load() })
        action({ icon: $r('app.media.ic_calendar_month'), label: '收听日历', color: r.p.ink, tap: () => r.go('calendar', this.today) })
        action({ icon: $r('app.media.ic_track_changes'), label: '设置每日目标', color: r.p.ink, tap: () => { r.panel = 'goal'; } })
      }.width('100%').padding({ left: 6, right: 6 })
    } else if (this.route.name === 'calendar') {
      Row() {
        backTitle({ title: '收听日历' })
        if (this.current !== this.today) { link({ label: '今天', tap: () => this.selectDay(this.today) }) }
        if (this.local && this.mode === 1 && this.ms.size) {
          action({ icon: $r('app.media.ic_more_horiz'), label: '管理本机记录', color: r.p.ink,
            tap: () => { r.panel = 'manageListening'; } })
        }
      }.width('100%').padding({ left: 6, right: 13 })
    } else { header({ title: '听书统计' }) }
  }

  build() {
    Stack() {
      Column() {
        this.topBar()
        Scroll() {
          Column() {
            if (this.route.name === 'stats') {
              Segments({ labels: ['今天', '近 7 天', '近 30 天'], index: this.tab, choose: (i: number) => {
                this.tab = i;
                this.range = [1, 7, 30][i];
                this.load(true);
              } })
            } else if (this.route.name === 'calendar') {
              Segments({ labels: ['已同步', '本机记录'], index: this.mode, choose: (i: number) => {
                this.mode = i;
                this.load(true);
              } })
            }
            if (this.busy && !this.stats) { loading({}) }
            else if (this.stats) {
              if (this.issue) { link({ label: this.issue, color: r.p.orange, tap: () => this.load() }) }
              if (this.route.name === 'stats') { this.statistics() }
              else if (this.route.name === 'journal') { this.journal() }
              else { this.monthGrid() }
            } else if (this.issue) {
              failure({ message: this.issue, retry: () => this.load() })
            }
          }.width('100%').padding({ top: 7, left: 19, right: 19, bottom: reach() })
        }.width('100%').layoutWeight(1).scrollBar(BarState.Off).align(Alignment.Top)
      }.width('100%').height('100%').constraintSize({ maxWidth: 720 })
      if (r.panel === 'manageListening' && this.local && this.mode === 1 && r.routes[r.routes.length - 1]?.key === this.route.key) {
        ReaderSheet({ title: '管理本机记录' }) {
          caption({ text: '仅清除本机统计。已同步的足迹、进度和书签都会保留。', color: r.p.muted })
          if (this.details.length) {
            navRow({ icon: $r('app.media.ic_event_busy'), name: '清除 ' + dayLabel(this.current) + ' 的足迹',
              tap: () => { this.clearing = this.current; r.panel = 'clearListening'; } })
          }
          navRow({ icon: $r('app.media.ic_delete'), name: '清除全部本机足迹', tint: r.p.danger,
            tap: () => { this.clearing = ''; r.panel = 'clearListening'; } })
        }
      } else if (r.panel === 'clearListening' && this.local && this.mode === 1 && r.routes[r.routes.length - 1]?.key === this.route.key) {
        ConfirmSheet({ title: this.clearing ? '清除当天足迹' : '清除全部本机足迹', label: '确认清除',
          description: '将移除' + (this.clearing ? dayLabel(this.clearing) + ' 的时长统计' : '当前账号在此设备上的所有收听时长统计') +
            '。进度、书签和待同步记录会保留。此操作无法撤销。', confirm: () => this.clearListening() })
      } else if (r.panel === 'goal' && r.routes[r.routes.length - 1]?.key === this.route.key) {
        ReaderSheet({ title: '每日收听目标' }) {
          caption({ text: '目标保存在这台设备上，达到目标后可以继续收听。', color: r.p.muted })
          ForEach([0, 10, 15, 20, 30, 45, 60, 90, 120], (n: number) => {
            option({ text: n ? n + ' 分钟' : '关闭', selected: this.goal === n, choose: () => this.setGoal(n) })
          }, (n: number) => String(n))
        }
      }
    }.width('100%').height('100%')
  }
}
