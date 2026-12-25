import { left, message, percent, periodName, Reading, resetText } from '../model/Quota';

@Component
export struct Meters {
  @StorageProp('reading') reading: Reading = new Reading('loading');
  @StorageProp('syncing') syncing: boolean = false;
  small: boolean = false;
  @State now: number = Date.now();
  private tick: number = -1;
  private segments: number[] = Array.from({ length: 32 }, (_v: Object, i: number) => i);

  aboutToAppear(): void {
    this.tick = setInterval(() => { this.now = Date.now(); }, 15000);
  }

  aboutToDisappear(): void {
    clearInterval(this.tick);
  }

  private remaining(i: number): number {
    const p = this.reading.periods[i];
    return p ? left(p, Math.max(this.now, this.reading.time)) : -1;
  }

  private tone(i: number): Resource {
    const n = this.remaining(i);
    if (n < 0) return $r('app.color.track');
    if (n <= 10) return $r('app.color.critical');
    return n <= 25 ? $r('app.color.low') : $r('app.color.accent');
  }

  private fillWidth(i: number, index: number): string {
    const fill = this.remaining(i) * this.segments.length - index * 100;
    return `${Math.max(0, Math.min(100, fill))}%`;
  }

  @Builder
  breakdown(i: number) {
    Column({ space: 16 }) {
      Row({ space: 8 }) {
        Circle().width(9).height(9).fill(this.tone(i))
        Text(`${periodName(this.reading.periods[i], i)}额度`).fontSize(15).fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.ink')).layoutWeight(1)
        if (this.remaining(i) >= 0) {
          Text(`已用 ${percent(Math.round((100 - this.remaining(i)) * 10) / 10)}`)
            .fontSize(13).fontColor($r('app.color.secondary'))
        }
      }.width('100%')
      Row({ space: 9 }) {
        Text(percent(this.remaining(i))).fontSize(37).fontWeight(FontWeight.Bold)
          .fontColor(this.remaining(i) >= 0 && this.remaining(i) <= 25 ? this.tone(i) : $r('app.color.ink'))
        if (this.remaining(i) >= 0) {
          Text('剩余').fontSize(14).fontColor($r('app.color.secondary')).margin({ top: 11 })
        }
      }.width('100%')
      Row({ space: 3 }) {
        ForEach(this.segments, (index: number) => {
          Row() {
            Row().height('100%').width(this.fillWidth(i, index)).backgroundColor(this.tone(i))
          }.height(22).layoutWeight(1).backgroundColor($r('app.color.track')).borderRadius(2).clip(true)
        }, (index: number) => index.toString())
      }.width('100%').accessibilityText(`剩余额度 ${percent(this.remaining(i))}`)
      Divider().color($r('app.color.line'))
      Row({ space: 7 }) {
        Image($r('app.media.ic_clock')).width(15).height(15).fillColor($r('app.color.secondary'))
        Text(resetText(this.reading.periods[i], this.now, true)).fontSize(13)
          .fontColor($r('app.color.secondary')).layoutWeight(1)
      }.width('100%')
    }.width('100%').padding(19).backgroundColor($r('app.color.surface'))
    .border({ width: 1, color: $r('app.color.line'), radius: 10 })
    .shadow({ radius: 6, offsetY: 2, color: $r('app.color.shadow') })
  }

  @Builder
  meter(i: number) {
    if (!this.small) {
      this.breakdown(i)
    } else {
      Column({ space: 6 }) {
        Row({ space: 8 }) {
          Text(periodName(this.reading.periods[i], i)).fontWeight(FontWeight.Medium)
            .fontSize(14).fontColor($r('app.color.ink'))
          Text(resetText(this.reading.periods[i], this.now, true)).fontSize(12)
            .fontColor($r('app.color.secondary')).layoutWeight(1).maxLines(1).minFontSize(10)
          Text(percent(this.remaining(i))).fontWeight(FontWeight.Bold)
            .fontSize(this.reading.periods.length === 1 ? 27 : 20)
            .fontColor(this.remaining(i) >= 0 && this.remaining(i) <= 25 ? this.tone(i) : $r('app.color.ink'))
        }.width('100%')
        Progress({ value: Math.max(0, this.remaining(i)), total: 100, type: ProgressType.Linear })
          .style({ strokeWidth: 5 }).color(this.tone(i)).backgroundColor($r('app.color.track')).width('100%')
      }.width('100%')
    }
  }

  build() {
    Column({ space: 14 }) {
      if (this.reading.periods.length > 0) {
        this.meter(0)
        if (this.reading.periods.length > 1) {
          this.meter(1)
        }
      } else {
        Column({ space: 7 }) {
          Text(this.syncing ? '正在同步' : message(this.reading.status)).fontSize(this.small ? 16 : 21)
            .fontColor($r('app.color.ink')).fontWeight(FontWeight.Medium)
          if (!this.syncing) {
            Text(this.small ? '打开「余量」检查连接' : '连接后可查看各周期的剩余额度和重置时间')
              .fontSize(13).fontColor($r('app.color.secondary')).textAlign(TextAlign.Center)
          }
        }.width('100%').height(this.small ? 88 : 120).justifyContent(FlexAlign.Center)
      }
    }.width('100%')
  }
}

@Component
export struct ToolButton {
  glyph: Resource = $r('app.media.ic_refresh');
  hint: string = '';
  action: () => void = () => {};
  @State hovered: boolean = false;
  @Prop inactive: boolean = false;

  build() {
    Button({ type: ButtonType.Normal }) {
      Image(this.glyph).width(18).height(18).fillColor($r('app.color.ink'))
    }.width(34).height(34).borderRadius(7).padding(0)
    .backgroundColor(this.hovered ? $r('app.color.track') : Color.Transparent).enabled(!this.inactive)
    .onHover((hovered: boolean) => { this.hovered = hovered; })
    .accessibilityText(this.hint).onClick(() => { this.action(); })
  }
}
