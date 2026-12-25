import { clock, left, message, percent, periodName, Reading, resetText } from '../model/Quota';

@Component
export struct Meters {
  @StorageProp('reading') reading: Reading = new Reading('loading');
  @StorageProp('syncing') syncing: boolean = false;
  small: boolean = false;
  @State now: number = Date.now();
  private tick: number = -1;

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

  @Builder
  meter(i: number) {
    Column({ space: this.small ? 5 : 8 }) {
      Row({ space: 8 }) {
        Text(periodName(this.reading.periods[i], i)).fontWeight(FontWeight.Medium)
          .fontSize(this.small ? 14 : 16).fontColor($r('app.color.ink'))
        Text(resetText(this.reading.periods[i], this.now, true)).fontSize(this.small ? 12 : 13)
          .fontColor($r('app.color.secondary')).layoutWeight(1).maxLines(1).minFontSize(10)
        Text(percent(this.remaining(i))).fontWeight(FontWeight.Bold).fontSize(this.small ? 22 : 30)
          .fontColor(this.remaining(i) >= 0 && this.remaining(i) <= 25 ? this.tone(i) : $r('app.color.ink'))
      }.width('100%')
      Progress({ value: Math.max(0, this.remaining(i)), total: 100, type: ProgressType.Linear })
        .style({ strokeWidth: this.small ? 6 : 8 }).color(this.tone(i)).backgroundColor($r('app.color.track')).width('100%')
    }.width('100%')
  }

  build() {
    Column({ space: this.small ? 15 : 23 }) {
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
  @Prop inactive: boolean = false;

  build() {
    Button({ type: ButtonType.Circle }) {
      Image(this.glyph).width(18).height(18).fillColor($r('app.color.ink'))
    }.width(34).height(34).backgroundColor(Color.Transparent).enabled(!this.inactive)
    .accessibilityText(this.hint).onClick(() => { this.action(); })
  }
}
