import { r } from '../model/Reader';
import { alpha, glyph, mix } from './Theme';

// These small views subscribe to meter updates independently of the full
// player, book list and playback metadata.
@ComponentV2
export struct SoundBars {
  @Param ink: string = '#00695C';
  @Param fallback: boolean = false;

  build() {
    if (r.light) {
      Row() {
        ForEach([0, 1, 2, 3, 4, 5, 6, 7], (index: number) => {
          Row().width(1.7).height(1.1 + (r.light?.levels[index] ?? 0) * 13.6).borderRadius(1)
            .backgroundColor(this.ink).animation({ duration: r.p.move ? 65 : 0, curve: Curve.Linear })
        }, (index: number) => String(index))
      }.width(21).height(17).justifyContent(FlexAlign.SpaceBetween).accessibilityLevel('no')
    } else if (this.fallback) {
      glyph({ icon: $r('app.media.ic_graphic_eq'), color: this.ink, size: 17 })
    }
  }
}

@ComponentV2
export struct CoverHalo {
  @Param ink: string = '#2F5954';

  @Computed
  get energy(): number { return r.light?.intensity ?? 0; }

  build() {
    Row().width('100%').height('100%').borderRadius(21)
      .border({ width: 1.8, radius: 21, color: alpha(mix(this.ink || '#2F5954', '#FFFFFF', 0.62),
        (r.pp.dark ? 0.54 : 0.35) + this.energy * 0.44) })
      .shadow({ radius: 16 + 22 * this.energy, color: alpha(this.ink || '#2F5954', 0.27 + this.energy * 0.39) })
      .linearGradient({ angle: 136, colors: [[alpha('#FFFFFF', 0.14 + this.energy * 0.09), 0],
        ['#00FFFFFF', 0.26], ['#00FFFFFF', 0.83], [alpha(this.ink || '#2F5954', 0.19), 1]] })
      .animation({ duration: r.pp.move ? 126 : 0, curve: Curve.EaseOut })
      .hitTestBehavior(HitTestMode.None).accessibilityLevel('no')
  }
}

@ComponentV2
export struct DockReflection {
  build() {
    if (r.light) {
      Row().width('100%').height('100%').borderRadius(38)
        .border({ width: 1.6, radius: 38, color: alpha(mix(r.p.primary, '#FFFFFF', 0.43), r.light.intensity * 0.62) })
        .animation({ duration: r.p.move ? 105 : 0, curve: Curve.EaseOut })
        .hitTestBehavior(HitTestMode.None).accessibilityLevel('no')
    }
  }
}
