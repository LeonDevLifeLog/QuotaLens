let quotaStorage = new LocalStorage();

@Entry(quotaStorage)
@Component
struct QuotaWidget {
  @LocalStorageProp('statusText') statusText: string = '待连接 Codex';
  @LocalStorageProp('count') count: number = 0;
  @LocalStorageProp('labelA') labelA: string = '';
  @LocalStorageProp('labelB') labelB: string = '';
  @LocalStorageProp('leftA') leftA: number = -1;
  @LocalStorageProp('leftB') leftB: number = -1;
  @LocalStorageProp('resetA') resetA: string = '';
  @LocalStorageProp('resetB') resetB: string = '';
  @LocalStorageProp('formWidth') formWidth: number = 0;

  private valid(value: number): boolean {
    return typeof value === 'number' && value >= 0 && value <= 100;
  }

  private remaining(second: boolean): number {
    return second ? this.leftB : this.leftA;
  }

  private tone(value: number, bar: boolean): Resource {
    if (this.valid(value)) {
      if (value <= 10) return $r('app.color.critical');
      if (value <= 25) return $r('app.color.low');
    }
    return bar ? $r('app.color.skyFill') : $r('app.color.skyInk');
  }

  private amount(value: number): string {
    return this.valid(value) ? `${value}%` : '待更新';
  }

  private reset(second: boolean): string {
    return (second ? this.resetB : this.resetA) || '重置时间未知';
  }

  private pairing(): boolean {
    return !this.statusText || this.statusText === '待连接 Codex' || this.statusText === '连接 Codex';
  }

  private manualEmpty(): boolean {
    return this.count === 0 && this.statusText === '点击刷新查看额度';
  }

  private description(): string {
    if (this.manualEmpty()) return '点右上刷新';
    if (this.count === 0) return this.pairing() ? '连接 Codex，查看剩余额度' : this.statusText;
    const first = `${this.labelA}剩余${this.amount(this.leftA)}，${this.reset(false)}`;
    return this.count > 1 ? `${first}，${this.labelB}剩余${this.amount(this.leftB)}，${this.reset(true)}` : first;
  }

  @Builder
  heading(tile: boolean) {
    Row({ space: tile ? 5 : 8 }) {
      Text('Codex').fontWeight(FontWeight.Bold).fontColor($r('app.color.skyInk'))
        .minFontSize(12).maxFontSize(tile ? 14 : 16).maxLines(1)
      Text(this.count === 1 ? `${this.labelA}剩余` : '剩余额度')
        .minFontSize(9).maxFontSize(tile ? 11 : 12).maxLines(1).layoutWeight(1)
        .fontWeight(FontWeight.Medium).fontColor($r('app.color.skySoft'))
      if (!tile && this.count > 0) {
        Text(this.statusText).minFontSize(9).maxFontSize(11).maxLines(1)
          .constraintSize({ maxWidth: '36%' }).fontColor($r('app.color.skySoft'))
      }
    }.width('100%').height('23%').padding({ right: 42 })
  }

  @Builder
  single(tile: boolean) {
    Column() {
      if (this.valid(this.leftA)) {
        Row({ space: 2 }) {
          Text(`${this.leftA}`).fontWeight(FontWeight.Bold).fontColor($r('app.color.skyInk'))
            .minFontSize(18).maxFontSize(tile ? 42 : 50).maxLines(1).height('100%')
            .constraintSize({ maxWidth: '80%' })
          Text('%').fontWeight(FontWeight.Medium).fontColor($r('app.color.skyInk'))
            .minFontSize(11).maxFontSize(tile ? 16 : 20).maxLines(1)
            .constraintSize({ maxWidth: '18%' }).margin({ top: 10 })
        }.width(tile ? '89%' : '100%').layoutWeight(1)
        if (!tile) {
          Progress({ value: this.leftA, total: 100, type: ProgressType.Linear })
            .width('90%').style({ strokeWidth: 5 }).borderRadius(3).clip(true)
            .color(this.tone(this.leftA, true))
            .backgroundColor($r('app.color.skyTrack')).margin({ bottom: 6 })
        }
      } else {
        Text('待更新').fontColor($r('app.color.skyInk')).fontWeight(FontWeight.Bold)
          .minFontSize(18).maxFontSize(tile ? 23 : 28).maxLines(1).layoutWeight(1)
      }
      Text(this.reset(false)).fontColor($r('app.color.skySoft')).maxLines(1)
        .minFontSize(9).maxFontSize(tile ? 11 : 12).height(18).constraintSize({ maxWidth: '100%' })
        .padding({ left: tile ? 5 : 0, right: tile ? 5 : 0 }).borderRadius(9)
        .backgroundColor(tile ? $r('app.color.skyGlass') : Color.Transparent)
    }.width(tile ? '70%' : '45%').height(tile ? '53%' : '60%').alignItems(HorizontalAlign.Start)
  }

  @Builder
  periodValue(second: boolean, tile: boolean) {
    Text(this.amount(this.remaining(second))).fontColor(this.tone(this.remaining(second), false))
      .fontWeight(FontWeight.Bold).minFontSize(tile ? 12 : 17).maxFontSize(tile ? 18 : 31)
      .maxLines(1).height('100%').constraintSize({ maxWidth: tile ? '60%' : '100%' })
  }

  @Builder
  period(second: boolean, tile: boolean) {
    Column({ space: tile ? 2 : 3 }) {
      if (!tile) {
        Text(second ? this.labelB : this.labelA).fontColor($r('app.color.skySoft'))
          .fontWeight(FontWeight.Medium).minFontSize(10).maxFontSize(13).maxLines(1).height(16)
      }
      Row({ space: 4 }) {
        if (tile) {
          Text(second ? this.labelB : this.labelA).fontColor($r('app.color.skySoft'))
            .fontWeight(FontWeight.Medium).minFontSize(9).maxFontSize(12).maxLines(1).layoutWeight(1)
        }
        this.periodValue(second, tile)
      }.width('100%').layoutWeight(1)
      // Reserve the same space for an expired period without drawing a zero-value track.
      Row() {
        if (this.valid(this.remaining(second))) {
          Progress({ value: this.remaining(second), total: 100, type: ProgressType.Linear })
            .width('100%').height(3).style({ strokeWidth: 3 }).borderRadius(2).clip(true)
            .color(this.tone(this.remaining(second), true)).backgroundColor($r('app.color.skyTrack'))
        }
      }.width('100%').height(3)
      Text(this.reset(second)).minFontSize(9).maxFontSize(tile ? 11 : 12).maxLines(1)
        .fontColor($r('app.color.skySoft')).width('100%').height(tile ? 14 : 15)
    }.layoutWeight(1).alignItems(HorizontalAlign.Start)
    .width('100%').height('100%').padding({ left: tile ? 0 : 9, right: tile ? 0 : 9,
      top: tile ? 0 : 5, bottom: tile ? 0 : 5 }).borderRadius(12)
    .backgroundColor(tile ? Color.Transparent : $r('app.color.skyGlass'))
  }

  @Builder
  dual(tile: boolean) {
    if (tile) {
      Column({ space: 4 }) {
        this.period(false, true)
        this.period(true, true)
      }.width('80%').height('70%').padding({ top: 4, bottom: 4, left: 7, right: 7 })
      .borderRadius(12).backgroundColor($r('app.color.skyGlass'))
    } else {
      Row({ space: 10 }) {
        this.period(false, false)
        this.period(true, false)
      }.width('94.7%').height('66%')
    }
  }

  @Builder
  empty(tile: boolean) {
    Column({ space: 6 }) {
      Text(this.manualEmpty() ? '点右上刷新' : this.pairing() ? $r('app.string.app_name') : this.statusText).fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.skyInk')).minFontSize(12).maxFontSize(tile ? 19 : 23)
        .maxLines(this.manualEmpty() ? 1 : 2).constraintSize({ maxWidth: '100%', maxHeight: '58%' })
      if (!this.manualEmpty() && this.statusText !== '正在同步') {
        Text(this.pairing() ? '连接 Codex  ›' : $r('app.string.open_app')).fontWeight(FontWeight.Medium)
          .minFontSize(10).maxFontSize(12).maxLines(1).fontColor($r('app.color.skyInk'))
          .height(26).padding({ left: 10, right: 10 }).borderRadius(13).backgroundColor($r('app.color.skyGlass'))
      }
    }.width(tile ? '64%' : '45%').height('54%').justifyContent(FlexAlign.Center).alignItems(HorizontalAlign.Start)
  }

  @Builder
  scene(tile: boolean) {
    Stack({ alignContent: Alignment.TopStart }) {
      Image(tile ? $r('app.media.peak_tile') : $r('app.media.summit'))
        .width('100%').height('100%').objectFit(ImageFit.Fill)
      Column() {
        this.heading(tile)
        if (this.count === 1) {
          this.single(tile)
        } else if (this.count > 1) {
          this.dual(tile)
        } else {
          this.empty(tile)
        }
      }.width('100%').height('100%').padding({ left: tile ? '7%' : '5%' }).alignItems(HorizontalAlign.Start)
    }.width('100%').height('100%')
  }

  build() {
    Stack({ alignContent: Alignment.TopEnd }) {
      Stack() {
        if (this.formWidth >= 240) {
          this.scene(false)
        } else if (this.formWidth > 0) {
          this.scene(true)
        } else {
          // Older bindings contain only reading fields. On narrow hosts the wide scene
          // wraps below the full-height spacer, outside this clipped viewport.
          this.scene(true)
          Flex({ wrap: FlexWrap.Wrap, alignContent: FlexAlign.Start }) {
            Row().width('1px').height('100%')
            Column() {
              this.scene(false)
            }.width(239).height('100%').constraintSize({ minWidth: 239 }).flexGrow(1)
          }.width('100%').height('100%').clip(true)
        }
      }.width('100%').height('100%').accessibilityGroup(true).accessibilityText(this.description())
      .accessibilityDescription($r('app.string.open_app_hint'))
      .onClick(() => { postCardAction(this, { action: 'router', abilityName: 'EntryAbility' }); })
      Row() {
        Row() {
          Image($r('app.media.ic_refresh')).width(16).height(16)
        }.width(28).height(28).borderRadius(14).backgroundColor($r('app.color.skyGlass')).justifyContent(FlexAlign.Center)
      }.width(40).height(40).justifyContent(FlexAlign.Center).accessibilityText('刷新额度')
      .onClick(() => { postCardAction(this, { action: 'message', params: { method: 'refresh' } }); })
    }.width('100%').height('100%').clip(true)
  }
}
