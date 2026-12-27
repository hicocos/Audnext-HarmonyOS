import { Want } from '@kit.AbilityKit';
import { FormExtensionAbility, formBindingData, formInfo } from '@kit.FormKit';
import { fileIo as fs } from '@kit.CoreFileKit';

// The extension runs in its own process. The shared directory contains
// empty form-ID markers only. Login and media data stay in the UIAbility.
export default class ReaderFormAbility extends FormExtensionAbility {
  private touch(id: string): void {
    if (!/^[0-9]{1,24}$/.test(id)) return;
    try {
      const directory = this.context.filesDir + '/reader-cards';
      if (!fs.accessSync(directory)) fs.mkdirSync(directory, true);
      const mark = fs.openSync(directory + '/' + id, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY);
      fs.closeSync(mark);
    } catch {}
  }

  onAddForm(want: Want): formBindingData.FormBindingData {
    const id = String(want.parameters?.[formInfo.FormParam.IDENTITY_KEY] ?? '');
    const dimension = Number(want.parameters?.[formInfo.FormParam.DIMENSION_KEY]);
    this.touch(id);
    return formBindingData.createFormBindingData({
      wide: dimension === formInfo.FormDimension.Dimension_2_4, formId: id
    });
  }

  onCastToNormalForm(formId: string): void {
    this.touch(formId);
  }

  onUpdateForm(formId: string): void {
    this.touch(formId);
  }

  onRemoveForm(formId: string): void {
    if (!/^[0-9]{1,24}$/.test(formId)) return;
    try { fs.unlinkSync(this.context.filesDir + '/reader-cards/' + formId); } catch {}
  }
}
