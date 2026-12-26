import { left, message, percent, periodName, Reading, resetText } from '../model/Quota';

@Component
export struct Meters {
  @StorageProp('reading') reading: Reading = new Reading('loading');
  @StorageProp('syncing') syncing: boolean = false;
  small: boolean = false;
  @State now: number = Date.now();
  @State cardWidth: number = 0;
  private tick: number = -1;

  aboutToAppear(): void {
    this.now = Date.now();
    this.tick = setInterval(() => { this.now = Date.now(); }, 15000);
  }

  aboutToDisappear(): void {
    clearInterval(this.tick);
  }

  private primary(): number {
    return this.reading.periods.length > 1 && this.reading.periods[1].minutes === 10080 ? 1 : 0;
  }

  private remaining(i: number): number {
    const p = this.reading.periods[i];
    return p ? left(p, Math.max(this.now, this.reading.time)) : -1;
  }

  private used(i: number): string {
    return `已用 ${percent(Math.round((100 - this.remaining(i)) * 10) / 10)}`;
  }

  private countdown(i: number): string {
    const p = this.reading.periods[i];
    const now = Math.max(this.now, this.reading.time);
    const minutes = Math.ceil((p.reset - now) / 60000);
    if (minutes < 1440) return resetText(p, now, true);
    const days = Math.floor(minutes / 1440);
    const hours = Math.floor(minutes % 1440 / 60);
    return `${days} 天${hours ? ` ${hours} 小时` : ''}后重置`;
  }

  private warning(i: number): string {
    const n = this.remaining(i);
    if (n < 0 || n > 25) return '';
    return n === 0 ? '已用尽' : n <= 10 ? '即将用尽' : '偏低';
  }

  private tone(i: number): Resource {
    if (!this.warning(i)) return $r('app.color.skyFill');
    return this.remaining(i) <= 10 ? $r('app.color.critical') : $r('app.color.low');
  }

  @Builder
  track(i: number, stroke: number) {
    Progress({ value: Math.max(0, this.remaining(i)), total: 100, type: ProgressType.Linear })
      .style({ strokeWidth: stroke, enableSmoothEffect: this.remaining(i) >= 0 })
      .color(this.tone(i)).backgroundColor($r('app.color.skyTrack')).width('100%').height(stroke)
      .accessibilityText(`剩余额度 ${percent(this.remaining(i))}`)
  }

  @Builder
  label(i: number, size: number) {
    Row({ space: 6 }) {
      Text(`${periodName(this.reading.periods[i], i)}额度 · 剩余`)
        .fontWeight(FontWeight.Medium).fontColor($r('app.color.skyInk')).layoutWeight(1)
        .maxLines(1).minFontSize(11).maxFontSize(size)
      if (this.warning(i)) {
        Text(this.warning(i)).fontSize(11).fontWeight(FontWeight.Medium).fontColor(this.tone(i))
          .padding({ left: 6, right: 6, top: 2, bottom: 2 }).borderRadius(10)
          .backgroundColor($r('app.color.surface'))
      }
    }.width('100%')
  }

  @Builder
  amount(i: number, size: number) {
    Row({ space: 4 }) {
      if (this.remaining(i) < 0) {
        Text('待更新').fontSize(this.small ? 25 : 32).fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.skyInk'))
      } else {
        Text(`${this.remaining(i)}`).fontWeight(FontWeight.Bold).fontColor($r('app.color.skyInk'))
          .maxLines(1).minFontSize(30).maxFontSize(size).constraintSize({ maxWidth: '79%' })
        Text('%').fontSize(size * 0.39).fontWeight(FontWeight.Medium).fontColor($r('app.color.skyInk'))
          .margin({ top: size * 0.35 })
      }
    }.width('100%').height(size * 1.2)
  }

  @Builder
  timing(i: number, size: number) {
    Row({ space: 5 }) {
      Image($r('app.media.ic_clock')).width(size).height(size)
      Text(this.countdown(i)).fontColor($r('app.color.skySoft')).layoutWeight(1)
        .maxLines(1).minFontSize(11).maxFontSize(size)
    }.width('100%')
  }

  @Builder
  scene(i: number, wide: boolean) {
    Column({ space: wide ? 12 : 8 }) {
      this.label(i, wide ? 17 : 15)
      this.amount(i, wide ? 76 : 60)
      this.track(i, 7)
      if (this.remaining(i) >= 0) {
        Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.SpaceBetween }) {
          Text(this.used(i)).fontColor($r('app.color.skySoft')).fontSize(13).margin({ right: 6 })
          if (this.reading.periods[i].reset > 0) {
            Text(resetText(this.reading.periods[i], Math.max(this.now, this.reading.time), false))
              .fontColor($r('app.color.skySoft')).fontSize(13)
          }
        }.width('100%')
      }
      this.timing(i, wide ? 15 : 14)
    }.width(wide ? '37%' : '57%').alignItems(HorizontalAlign.Start)
  }

  @Builder
  empty() {
    Column({ space: 8 }) {
      Text(this.syncing ? '正在同步' : this.small && this.reading.status === 'manual' ? '点右上刷新' : message(this.reading.status))
        .fontSize(this.small ? 16 : 21)
        .fontColor($r('app.color.skyInk')).fontWeight(FontWeight.Medium)
      if (!this.syncing && this.reading.status !== 'loading' && this.reading.status !== 'manual') {
        Text(this.small ? '打开「余量」查看连接' : '连接后可查看剩余额度和重置时间')
          .fontSize(13).fontColor($r('app.color.skySoft'))
      }
    }.alignItems(HorizontalAlign.Start)
  }

  @Builder
  banner(wide: boolean) {
    Stack({ alignContent: Alignment.Start }) {
      Image(wide ? $r('app.media.summit') : $r('app.media.peak_tile'))
        .width('100%').height('100%').objectFit(ImageFit.Fill).draggable(false)
      Column() {
        if (this.primary() === 1) {
          this.scene(1, wide)
        } else if (this.reading.periods.length > 0) {
          this.scene(0, wide)
        } else {
          Column() { this.empty() }.width(wide ? '37%' : '57%').alignItems(HorizontalAlign.Start)
        }
      }.width('100%').alignItems(HorizontalAlign.Start).translate({ x: '6%', y: wide ? -12 : -20 })
    }.width('100%').height(wide ? 340 : 300).borderRadius(26).clip(true)
    .shadow({ radius: 18, offsetY: 6, color: $r('app.color.shadow') })
  }

  @Builder
  secondary(i: number) {
    Column({ space: 10 }) {
      this.label(i, 15)
      Row({ space: 14 }) {
        Text(percent(this.remaining(i))).fontWeight(FontWeight.Bold).fontSize(26).fontColor($r('app.color.skyInk'))
        Column({ space: 7 }) {
          this.track(i, 5)
          this.timing(i, 13)
        }.layoutWeight(1)
      }.width('100%')
      if (this.remaining(i) >= 0) {
        Text(this.reading.periods[i].reset > 0 ?
          `${this.used(i)} · ${resetText(this.reading.periods[i], Math.max(this.now, this.reading.time), false)}` :
          this.used(i)).fontSize(13).fontColor($r('app.color.skySoft')).width('100%')
      }
    }.width('100%').padding(20).borderRadius(22).backgroundColor($r('app.color.surface'))
    .shadow({ radius: 12, offsetY: 4, color: $r('app.color.shadow') })
  }

  @Builder
  mini(i: number) {
    Column({ space: 4 }) {
      Row({ space: 5 }) {
        Text(periodName(this.reading.periods[i], i)).fontSize(13).fontColor($r('app.color.skyInk'))
        if (this.warning(i)) {
          Text(this.warning(i)).fontSize(11).fontColor(this.tone(i))
        }
        Text(percent(this.remaining(i))).fontWeight(FontWeight.Bold).fontColor($r('app.color.skyInk'))
          .layoutWeight(1).textAlign(TextAlign.End).maxLines(1).minFontSize(13).maxFontSize(19)
      }.width('100%')
      this.track(i, 4)
      this.timing(i, 12)
    }.width('100%')
  }

  build() {
    Column({ space: this.small ? 9 : 16 }) {
      if (!this.small) {
        if (this.cardWidth >= 560) {
          this.banner(true)
        } else {
          this.banner(false)
        }
        if (this.primary() === 1) {
          this.secondary(0)
        } else if (this.reading.periods.length > 1) {
          this.secondary(1)
        }
      } else if (this.reading.periods.length > 1) {
        this.mini(0)
        this.mini(1)
      } else if (this.reading.periods.length === 1) {
        Column({ space: 6 }) {
          this.label(0, 13)
          this.amount(0, 42)
          this.track(0, 5)
          this.timing(0, 13)
        }.width('100%')
      } else {
        this.empty()
      }
    }.width('100%').alignItems(HorizontalAlign.Start)
    .onAreaChange((_old: Area, area: Area) => { this.cardWidth = Number(area.width); })
  }
}

@Component
export struct ToolButton {
  glyph: Resource = $r('app.media.ic_refresh');
  hint: string = '';
  action: () => void = () => {};
  scenic: boolean = false;
  @State hovered: boolean = false;
  @Prop inactive: boolean = false;

  build() {
    Button({ type: ButtonType.Circle }) {
      Image(this.glyph).width(18).height(18)
    }.width(34).height(34).padding(0)
    .backgroundColor(this.hovered ? $r('app.color.track') : this.scenic ? $r('app.color.skyGlass') : Color.Transparent)
    .enabled(!this.inactive).opacity(this.inactive ? 0.55 : 1)
    .scale({ x: this.hovered ? 1.05 : 1, y: this.hovered ? 1.05 : 1 })
    .animation({ duration: 140, curve: Curve.EaseOut })
    .onHover((hovered: boolean) => { this.hovered = hovered; })
    .accessibilityText(this.hint).onClick(() => { this.action(); })
  }
}
