import { left, message, percent, periodName, Reading } from '../model/Quota';
import { ResetLabel, resetLabel } from '../model/ResetLabel';
import { MountainScene } from './MountainScene';

@Component
export struct Meters {
  @StorageProp('reading') reading: Reading = new Reading('loading');
  @StorageProp('syncing') syncing: boolean = false;
  small: boolean = false;
  @State now: number = Date.now();
  @State cardWidth: number = 0;
  @State sceneHeight: number = 0;
  @State sceneFailed: boolean = false;
  private tick: number = -1;

  aboutToAppear(): void {
    this.now = Date.now();
    this.tick = setInterval(() => { this.now = Date.now(); }, 15000);
  }

  aboutToDisappear(): void {
    clearInterval(this.tick);
  }

  private cardSize(): number {
    return this.reading.periods.length > 1 && this.cardWidth >= 640 ? (this.cardWidth - 16) / 2 : this.cardWidth;
  }

  private ringSize(): number {
    return Math.min(112, Math.floor(this.cardSize() * 0.26));
  }

  private reset(i: number): ResetLabel {
    return resetLabel(this.reading.periods[i].reset, Math.max(this.now, this.reading.time));
  }

  private title(i: number): string {
    return `${periodName(this.reading.periods[i], i)}剩余`;
  }

  private remaining(i: number): number {
    const p = this.reading.periods[i];
    return p ? left(p, Math.max(this.now, this.reading.time)) : -1;
  }

  private used(i: number): string {
    return `已用 ${percent(Math.round((100 - this.remaining(i)) * 10) / 10)}`;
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
      .accessibilityLevel('no')
  }

  @Builder
  label(i: number, size: number) {
    Row({ space: 6 }) {
      Text(this.title(i))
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
  amount(i: number, size: number, scenic: boolean, compact: boolean) {
    Row({ space: compact ? 1 : 3 }) {
      if (this.remaining(i) < 0) {
        Text('待更新').fontWeight(FontWeight.Medium).fontColor($r('app.color.skySoft'))
          .maxLines(1).minFontSize(12).maxFontSize(compact ? 16 : 25)
      } else {
        Text(`${this.remaining(i)}`).fontWeight(FontWeight.Bold)
          .fontColor(scenic ? $r('app.color.skyInk') : $r('app.color.ink'))
          .maxLines(1).minFontSize(this.small ? 12 : 22).maxFontSize(size)
          .constraintSize({ maxWidth: '75%' })
        Text('%').fontWeight(FontWeight.Medium)
          .fontColor(scenic ? $r('app.color.skySoft') : $r('app.color.secondary'))
          .maxLines(1).minFontSize(10).maxFontSize(compact ? 13 : size * 0.48)
          .constraintSize({ maxWidth: '21%' }).margin({ bottom: size * 0.09 })
      }
    }.width('100%').alignItems(VerticalAlign.Bottom)
    .justifyContent(compact ? FlexAlign.End : FlexAlign.Start)
    .accessibilityGroup(true).accessibilityText(percent(this.remaining(i)))
  }

  @Builder
  timing(i: number, size: number) {
    Row({ space: 5 }) {
      Image($r('app.media.ic_clock')).width(size).height(size).draggable(false).accessibilityLevel('no')
      Text(this.reset(i).compact).fontColor($r('app.color.skySoft')).layoutWeight(1)
        .maxLines(1).minFontSize(11).maxFontSize(size)
    }.width('100%')
  }

  @Builder
  heading(i: number, scenic: boolean) {
    Flex({ wrap: FlexWrap.Wrap, alignItems: ItemAlign.Center, justifyContent: FlexAlign.SpaceBetween }) {
      Text(this.title(i))
        .fontSize(17).fontWeight(FontWeight.Medium).margin({ right: 8 })
        .fontColor(scenic ? $r('app.color.skyInk') : $r('app.color.ink'))
      if (this.warning(i)) {
        Text(this.warning(i)).fontSize(13).fontWeight(FontWeight.Medium).fontColor(this.tone(i))
          .padding({ left: 8, right: 8, top: 3, bottom: 3 }).borderRadius(12)
          .backgroundColor(scenic ? $r('app.color.surface') : $r('app.color.rail'))
      }
    }.width('100%').constraintSize({ minHeight: 26 })
  }

  @Builder
  resetInfo(i: number, scenic: boolean) {
    Row({ space: 6 }) {
      Image($r('app.media.ic_clock')).width(16).height(16).margin({ top: 4 })
        .draggable(false).accessibilityLevel('no')
      // Wrap whole labels using the measured text (including font scale), not a vp breakpoint.
      Flex({ wrap: FlexWrap.Wrap, alignItems: ItemAlign.Center }) {
        Text(this.reset(i).absolute).fontSize(15).fontWeight(FontWeight.Medium)
          .fontColor(scenic ? $r('app.color.skyInk') : $r('app.color.ink'))
          .margin({ top: 3, right: 8 })
        if (this.reset(i).relative) {
          Text(this.reset(i).relative).fontSize(14).margin({ top: 3 })
            .fontColor(scenic ? $r('app.color.skySoft') : $r('app.color.secondary'))
        }
      }.layoutWeight(1)
    }.width('100%').alignItems(VerticalAlign.Top)
  }

  @Builder
  scene(wide: boolean) {
    Column({ space: 10 }) {
      this.heading(0, true)
      if (this.remaining(0) >= 0) {
        this.amount(0, wide ? 80 : 56, true, false)
        Column({ space: 8 }) {
          this.track(0, 8)
          Text(this.used(0)).fontSize(14).fontColor($r('app.color.skySoft'))
        }.width('100%').alignItems(HorizontalAlign.Start)
      } else {
        Text('待更新').fontSize(32).fontWeight(FontWeight.Medium).fontColor($r('app.color.skySoft'))
      }
      this.resetInfo(0, true)
    }.width('100%').alignItems(HorizontalAlign.Start)
  }

  @Builder
  empty() {
    Column({ space: 8 }) {
      Text(this.syncing ? '正在同步' : this.small && this.reading.status === 'manual' ? '点右上刷新' : message(this.reading.status))
        .fontSize(this.small ? 16 : 21)
        .fontColor($r('app.color.skyInk')).fontWeight(FontWeight.Medium)
      if (!this.syncing && this.reading.status !== 'loading' && this.reading.status !== 'manual') {
        Text(this.small ? '打开主窗口' : '连接后可查看剩余额度和重置时间')
          .fontSize(13).fontColor($r('app.color.skySoft'))
      }
    }.alignItems(HorizontalAlign.Start)
  }

  @Builder
  banner(wide: boolean) {
    Stack({ alignContent: Alignment.TopStart }) {
      // Absolute decoration: never resolve a percentage height against the Scroll viewport.
      MountainScene({ wide: wide, onFailure: () => {
        if (wide === (this.cardWidth >= 560)) {
          this.sceneFailed = true;
        }
      } }).width('100%').height(this.sceneHeight || (wide ? 310 : 276))
        .position({ x: 0, y: 0 }).hitTestBehavior(HitTestMode.None).accessibilityLevel('no')
      // Only this padded foreground determines the card height, including wrapped lines.
      Column() {
        if (this.reading.periods.length === 1) {
          this.scene(wide)
        } else {
          this.empty()
        }
      }.width('100%').constraintSize({ minHeight: wide ? 310 : 276 })
      .alignItems(HorizontalAlign.Start).justifyContent(FlexAlign.Center)
      .padding({ left: '6%', right: wide ? '50%' : '38%', top: 28, bottom: wide ? 60 : 76 })
      .onSizeChange((_previous, current) => {
        const height = Number(current.height);
        if (Number.isFinite(height) && height > 0 && height !== this.sceneHeight) {
          this.sceneHeight = height;
        }
      })
    }.width('100%').borderRadius(24).clip(true)
    .backgroundColor($r('app.color.wash'))
    .linearGradient({ direction: GradientDirection.Right, colors: [[$r('app.color.wash'), 0], [$r('app.color.track'), 1]] })
    .shadow({ radius: 16, offsetY: 5, color: $r('app.color.shadow') })
    .accessibilityGroup(true)
  }

  @Builder
  cycle(i: number) {
    Column({ space: 16 }) {
      this.heading(i, false)
      Row({ space: 12 }) {
        if (this.remaining(i) >= 0) {
          Column({ space: 4 }) {
            this.amount(i, this.cardSize() >= 400 ? 60 : 48, false, false)
            Text(this.used(i)).fontSize(14).fontColor($r('app.color.secondary'))
          }.layoutWeight(1).alignItems(HorizontalAlign.Start)
          Progress({ value: this.remaining(i), total: 100, type: ProgressType.Ring })
            .style({ strokeWidth: this.ringSize() >= 96 ? 10 : 8, enableSmoothEffect: true })
            .width(this.ringSize()).height(this.ringSize()).backgroundColor($r('app.color.track'))
            .color(this.warning(i) ? this.tone(i) : $r('app.color.accent')).accessibilityLevel('no')
        } else {
          Text('待更新').fontSize(32).fontWeight(FontWeight.Medium).fontColor($r('app.color.secondary'))
        }
      }.width('100%').constraintSize({ minHeight: this.ringSize() })
      Divider().color($r('app.color.line')).accessibilityLevel('no')
      this.resetInfo(i, false)
    }.width('100%').alignItems(HorizontalAlign.Start).padding(this.cardSize() >= 400 ? 26 : 20)
    .backgroundColor($r('app.color.surface')).borderRadius(22)
    .shadow({ radius: 12, offsetY: 4, color: $r('app.color.shadow') })
    .accessibilityGroup(true)
  }

  @Builder
  mini(i: number) {
    Column({ space: 4 }) {
      Row({ space: 5 }) {
        Text(this.title(i)).fontColor($r('app.color.skyInk')).layoutWeight(1)
          .maxLines(1).minFontSize(10).maxFontSize(13).textOverflow({ overflow: TextOverflow.Ellipsis })
        if (this.warning(i)) {
          Text(this.warning(i)).maxLines(1).minFontSize(10).maxFontSize(11).fontColor(this.tone(i))
        }
        Column() {
          this.amount(i, 19, true, true)
        }.width(62).height(23).justifyContent(FlexAlign.Center)
      }.width('100%')
      this.track(i, 4)
      this.timing(i, 12)
    }.width('100%')
  }

  build() {
    Column({ space: this.small ? 9 : 16 }) {
      if (!this.small) {
        if (this.reading.periods.length < 2) {
          if (this.sceneFailed && this.reading.periods.length === 1) {
            this.cycle(0)
          } else if (this.sceneFailed) {
            Column() { this.empty() }.width('100%').alignItems(HorizontalAlign.Start)
              .padding(24).borderRadius(22).backgroundColor($r('app.color.surface')).accessibilityGroup(true)
          } else if (this.cardWidth >= 560) {
            this.banner(true)
          } else {
            this.banner(false)
          }
        } else if (this.cardWidth >= 640) {
          Row({ space: 16 }) {
            Column() { this.cycle(0) }.layoutWeight(1)
            Column() { this.cycle(1) }.layoutWeight(1)
          }.width('100%').alignItems(VerticalAlign.Top)
        } else {
          this.cycle(0)
          this.cycle(1)
        }
      } else if (this.reading.periods.length > 1) {
        this.mini(0)
        this.mini(1)
      } else if (this.reading.periods.length === 1) {
        Column({ space: 6 }) {
          this.label(0, 13)
          this.amount(0, 42, true, false)
          this.track(0, 5)
          this.timing(0, 13)
        }.width('100%')
      } else {
        this.empty()
      }
    }.width('100%').alignItems(HorizontalAlign.Start)
    .onAreaChange((_old: Area, area: Area) => {
      const width = Number(area.width);
      if (width > 0 && width !== this.cardWidth) {
        if ((width >= 560) !== (this.cardWidth >= 560)) {
          this.sceneFailed = false;
          this.sceneHeight = 0;
        }
        this.cardWidth = width;
      }
    })
  }
}

@Component
export struct ToolButton {
  glyph: Resource = $r('app.media.ic_refresh');
  hint: string = '';
  action: () => void = () => {};
  onHintHover: (value: string, active: boolean) => void = () => {};
  onHintFocus: (value: string, active: boolean) => void = () => {};
  @State private hovered: boolean = false;
  @State private focused: boolean = false;
  @Prop @Watch('inactiveChanged') inactive: boolean = false;
  private mounted: boolean = false;

  aboutToAppear(): void {
    this.mounted = true;
  }

  aboutToDisappear(): void {
    this.mounted = false;
    // Release the parent's hints without mutating state during teardown.
    if (this.hovered) this.onHintHover(this.hint, false);
    if (this.focused) this.onHintFocus(this.hint, false);
  }

  private inactiveChanged(): void {
    if (this.inactive) {
      this.setHover(false);
      this.setFocus(false);
    }
  }

  private setHover(hovered: boolean): void {
    if (!this.mounted || (hovered && this.inactive) || this.hovered === hovered) return;
    this.hovered = hovered;
    this.onHintHover(this.hint, hovered);
  }

  private setFocus(focused: boolean): void {
    if (!this.mounted || (focused && this.inactive) || this.focused === focused) return;
    this.focused = focused;
    this.onHintFocus(this.hint, focused);
  }

  build() {
    Button({ type: ButtonType.Circle }) {
      Image(this.glyph).width(18).height(18).draggable(false).accessibilityLevel('no')
    }.width(34).height(34).padding(0)
    .border({ width: 2, color: this.focused && !this.inactive ? $r('app.color.focus') : Color.Transparent })
    .backgroundColor(this.hovered && !this.inactive ? $r('app.color.track') : Color.Transparent)
    .enabled(!this.inactive).opacity(this.inactive ? 0.55 : 1)
    .focusable(!this.inactive)
    .onFocus(() => { this.setFocus(true); })
    .onBlur(() => { this.setFocus(false); })
    .onHover((hovered: boolean) => { this.setHover(hovered); })
    .accessibilityText(this.hint || '刷新额度').onClick(() => { this.action(); })
  }
}
