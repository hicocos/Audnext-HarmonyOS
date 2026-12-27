import { Cancellation } from '../core/Cancel';
import { Profile } from '../core/Models';
import { Frame, frame, moveFrame } from '../core/Portrait';
import { ApiError, CaptchaProof, explain } from '../core/Site';
import { r, Route } from '../model/Reader';
import { Artwork } from '../platform/Artwork';
import { cropAvatar, Picture, pickPicture } from '../platform/Portrait';
import { caption, glyph } from './Theme';
import { header, reach } from './Common';
import { ConfirmSheet } from './Drawer';
import { Verification } from './Verification';

@ComponentV2
export struct AvatarPage {
  @Param @Require profile: Profile;
  @Param @Require route: Route;
  @Local original?: Artwork;
  @Local picture?: Picture;
  @Local crop: Frame = frame(1, 1);
  @Local busy: boolean = false;
  @Local issue: string = '';
  private gestureStart: Frame = frame(1, 1);
  private client = r.client!;
  private signal = new Cancellation();

  aboutToAppear(): void {
    const id = this.profile.account.avatar_id;
    if (id) r.art?.load('/api/v1/me/avatar/' + id, false).then((value?: Artwork) => {
      if (this.current() && this.profile.account.avatar_id === id) this.original = value;
    });
  }

  aboutToDisappear(): void {
    this.signal.cancel();
  }

  private current(): boolean {
    return !this.signal.stopped && this.client === r.client && r.routes[r.routes.length - 1]?.key === this.route.key;
  }

  private async select(): Promise<void> {
    if (this.busy) return;
    this.busy = true;
    this.issue = '';
    try {
      const photo = await pickPicture();
      if (!photo || !this.current()) return;
      this.crop = frame(photo.width, photo.height);
      this.picture = photo;
    } catch {
      this.issue = '无法读取这张图片，请重新选择';
    } finally {
      this.busy = false;
    }
  }

  private async save(proof?: CaptchaProof): Promise<void> {
    if (this.busy || !this.picture || !this.current()) return;
    this.issue = '';
    if (!proof && this.profile.account.administrator === false &&
      this.profile.site.geetest?.scenes?.['avatar']?.after === 0) {
      r.panel = 'avatarVerify';
      return;
    }
    r.panel = '';
    this.busy = true;
    try {
      const data = await cropAvatar(this.picture, this.crop);
      if (!this.current()) return;
      const id = await this.client.saveAvatar(data, proof, this.signal);
      r.updateAvatar(this.client, id);
      if (this.current()) {
        this.picture = undefined;
        r.back();
        r.message('头像已更新');
      }
    } catch (e) {
      if (!this.current()) return;
      if (!proof && e instanceof ApiError && e.code === 'GEETEST_REQUIRED') r.panel = 'avatarVerify';
      else this.issue = explain(e as Error);
    } finally {
      this.busy = false;
    }
  }

  private async reset(): Promise<void> {
    if (this.busy || !this.current()) return;
    this.issue = '';
    this.busy = true;
    r.panel = '';
    try {
      await this.client.json<object>('DELETE', 'me/avatar', undefined, undefined, this.signal);
      r.updateAvatar(this.client);
      if (this.current()) {
        this.original = undefined;
        this.picture = undefined;
        r.message('已恢复默认头像');
      }
    } catch (e) {
      this.issue = explain(e as Error);
    } finally {
      this.busy = false;
    }
  }

  private change(base: Frame, zoom: number, dx: number = 0, dy: number = 0): void {
    const image = this.picture;
    if (!image || this.busy) return;
    this.crop = moveFrame(image.width, image.height, base, zoom, dx * base.edge / 204, dy * base.edge / 204);
  }

  @Builder
  preview() {
    Stack({ alignContent: Alignment.Center }) {
      if (this.picture) {
        Image(this.picture.pixels).draggable(false)
          .width(204 * this.picture.width / this.crop.edge).height(204 * this.picture.height / this.crop.edge)
          .objectFit(ImageFit.Fill)
          .position({ x: -this.crop.left * 204 / this.crop.edge, y: -this.crop.top * 204 / this.crop.edge })
      } else if (this.busy) {
        LoadingProgress().width(36).height(36).color(r.p.primary)
      } else if (this.original) {
        Image(this.original.pixels).width(204).height(204).objectFit(ImageFit.Cover).draggable(false)
      } else {
        Text(this.profile.account.username.slice(0, 1).toUpperCase()).fontSize(55).fontColor(r.p.primary)
      }
    }.width(204).height(204).clip(true).borderRadius(102).backgroundColor(this.picture ? '#FFFFFF' : r.p.selected)
      .accessibilityText(this.picture ? '头像裁剪预览' : '当前头像')
      .gesture(GestureGroup(GestureMode.Exclusive,
        PinchGesture({ fingers: 2 }).onActionStart(() => { this.gestureStart = this.crop; })
          .onActionUpdate((e: GestureEvent) => this.change(this.gestureStart, e.scale * this.gestureStart.zoom)),
        PanGesture({ fingers: 1 }).onActionStart(() => { this.gestureStart = this.crop; })
          .onActionUpdate((e: GestureEvent) => this.change(this.gestureStart, this.gestureStart.zoom, e.offsetX, e.offsetY))))
    if (this.picture) {
      caption({ text: '拖动图片调整位置，双指缩放或使用下方滑块。', color: r.p.muted, size: 14 })
      Row() {
        glyph({ icon: $r('app.media.ic_zoom_out'), color: r.p.primary })
        Slider({ value: this.crop.zoom, min: 1, max: 4, step: 0.01 }).layoutWeight(1)
          .selectedColor(r.p.primary).blockColor(r.p.primary).accessibilityText('头像缩放')
          .enabled(!this.busy).onChange((v: number) => this.change(this.crop, v))
        glyph({ icon: $r('app.media.ic_zoom_in'), color: r.p.primary })
      }.width('100%')
    }
  }

  build() {
    Stack() {
      Column() {
        header({ title: '设置头像' })
        Scroll() {
          Column({ space: 15 }) {
            this.preview()
            if (this.issue) { caption({ text: this.issue, color: r.p.danger, size: 14 }) }
            if (this.picture) {
              Button(this.busy ? '处理中…' : '保存头像').fontSize(16).fontColor(r.p.onPrimary).backgroundColor(r.p.primary)
                .width('100%').height(48).enabled(!this.busy).onClick(() => this.save())
            }
            Button(this.picture ? '重新选择' : '从相册选择').fontSize(16).fontColor(r.p.primary)
              .backgroundColor(r.p.selected).width('100%').height(48).enabled(!this.busy).onClick(() => this.select())
            caption({ text: '保存时只上传裁剪后的 256 × 256 像素头像。', color: r.p.muted, size: 14 })
            if (this.profile.account.avatar_id) {
              Button('恢复默认头像').fontSize(15).fontColor(r.p.danger).backgroundColor(Color.Transparent)
                .height(46).enabled(!this.busy).onClick(() => { r.panel = 'removeAvatar'; })
            }
          }.width('100%').padding({ left: 19, right: 19, top: 20, bottom: reach() })
        }.width('100%').layoutWeight(1).align(Alignment.Top).scrollBar(BarState.Off)
      }.width('100%').height('100%').constraintSize({ maxWidth: 560 })
      if (r.routes[r.routes.length - 1]?.key === this.route.key) {
        if (r.panel === 'removeAvatar') {
          ConfirmSheet({ title: '恢复默认头像', label: '恢复默认', description: '同时移除其他设备上的头像。',
            confirm: () => this.reset() })
        } else if (r.panel === 'avatarVerify') {
          Verification({ api: this.client, scene: 'avatar', cancel: () => { r.panel = ''; },
            accepted: (proof: CaptchaProof) => this.save(proof) })
        }
      }
    }.width('100%').height('100%')
  }
}
