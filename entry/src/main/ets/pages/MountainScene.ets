// The 500 x 400 transparent artwork includes the sun/moon. Only the sky stretches.
function rangeWidth(width: number, height: number, wide: boolean): number {
  return Math.min(width * (wide ? 0.68 : 0.54), height * 500 / 400);
}

@Component
export struct MountainScene {
  @Prop wide: boolean = false;
  onFailure: () => void = () => {};
  @State private sceneWidth: number = 0;
  @State private sceneHeight: number = 0;
  private active: boolean = false;
  private reported: boolean = false;

  aboutToAppear(): void {
    this.active = true;
  }

  aboutToDisappear(): void {
    this.active = false;
  }

  private reportFailure(): void {
    if (this.active && !this.reported) {
      this.reported = true;
      this.onFailure();
    }
  }

  build() {
    Stack({ alignContent: Alignment.BottomEnd }) {
      Image($r('app.media.mountain_sky'))
        .width('100%').height('100%').objectFit(ImageFit.Fill).draggable(false)
        .onError(() => { this.reportFailure(); })
      if (this.sceneWidth > 0 && this.sceneHeight > 0) {
        Image($r('app.media.mountain_range'))
          .width(rangeWidth(this.sceneWidth, this.sceneHeight, this.wide)).aspectRatio(500 / 400)
          .objectFit(ImageFit.Contain).draggable(false)
          .onError(() => { this.reportFailure(); })
      }
    }.width('100%').height('100%')
    .backgroundColor($r('app.color.wash'))
    .linearGradient({ direction: GradientDirection.Right, colors: [[$r('app.color.wash'), 0], [$r('app.color.track'), 1]] })
    .hitTestBehavior(HitTestMode.None).accessibilityLevel('no-hide-descendants')
    .onSizeChange((_previous, current) => {
      this.sceneWidth = Number(current.width);
      this.sceneHeight = Number(current.height);
    })
  }
}
