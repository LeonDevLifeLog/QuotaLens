let quotaStorage = new LocalStorage();

@Entry(quotaStorage)
@Component
struct QuotaWidget {
  @LocalStorageProp('statusText') statusText: string = '连接 Codex CLI';
  @LocalStorageProp('count') count: number = 0;
  @LocalStorageProp('labelA') labelA: string = '';
  @LocalStorageProp('labelB') labelB: string = '';
  @LocalStorageProp('leftA') leftA: number = -1;
  @LocalStorageProp('leftB') leftB: number = -1;
  @LocalStorageProp('resetA') resetA: string = '';
  @LocalStorageProp('resetB') resetB: string = '';

  private remaining(second: boolean): number {
    return second ? this.leftB : this.leftA;
  }

  @Builder
  quotaRow(second: boolean) {
    Column({ space: 5 }) {
      Row({ space: 8 }) {
        Text(second ? this.labelB : this.labelA).fontSize(13).fontWeight(FontWeight.Medium).fontColor($r('app.color.ink'))
        Text(second ? this.resetB : this.resetA).fontSize(11).fontColor($r('app.color.secondary')).layoutWeight(1).maxLines(1)
        Text(this.remaining(second) < 0 ? '待更新' : `${this.remaining(second)}%`).fontSize(this.count === 1 ? 26 : 18).fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.ink'))
      }.width('100%')
      Progress({ value: this.remaining(second) < 0 ? 0 : this.remaining(second), total: 100, type: ProgressType.Linear })
        .color(this.remaining(second) <= 10 ? $r('app.color.critical') : this.remaining(second) <= 25 ? $r('app.color.low') : $r('app.color.accent'))
        .backgroundColor($r('app.color.track')).width('100%').style({ strokeWidth: 5 })
    }.width('100%')
  }

  build() {
    Column() {
      Row({ space: 6 }) {
        Image($r('app.media.mark')).width(20).height(20)
        Text('Codex').fontSize(15).fontWeight(FontWeight.Bold).fontColor($r('app.color.ink'))
        Text('剩余').fontSize(12).fontColor($r('app.color.secondary'))
        Blank()
        if (this.count > 0) {
          Text(this.statusText).fontSize(11).fontColor($r('app.color.secondary'))
        }
        Row() {
          Image($r('app.media.ic_refresh')).width(17).height(17).fillColor($r('app.color.secondary'))
        }.width(32).height(32).justifyContent(FlexAlign.Center).accessibilityText('刷新额度')
        .onClick(() => { postCardAction(this, { action: 'message', params: { method: 'refresh' } }); })
      }.width('100%')
      Divider().color($r('app.color.line'))
      if (this.count === 0) {
        Column({ space: 5 }) {
          Text(this.statusText).fontSize(17).fontWeight(FontWeight.Medium).fontColor($r('app.color.ink'))
          Text('打开余量查看连接').fontSize(12).fontColor($r('app.color.secondary'))
        }.layoutWeight(1).justifyContent(FlexAlign.Center)
      } else {
        this.quotaRow(false)
        if (this.count > 1) {
          this.quotaRow(true)
        } else {
          if (this.leftA >= 0) {
            Text(`已用 ${Math.round((100 - this.leftA) * 10) / 10}%`).fontSize(12)
              .fontColor($r('app.color.secondary')).width('100%')
          }
        }
      }
    }.width('100%').height('100%').padding({ top: 8, bottom: 13, left: 16, right: 16 })
    .justifyContent(FlexAlign.SpaceBetween).backgroundColor($r('app.color.surface'))
    .onClick(() => { postCardAction(this, { action: 'router', abilityName: 'EntryAbility' }); })
  }
}
