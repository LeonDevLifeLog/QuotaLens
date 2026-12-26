import { Want } from '@kit.AbilityKit';
import { FormExtensionAbility, formBindingData, formInfo } from '@kit.FormKit';
import { Monitor, cardData } from '../model/Monitor';
import { Reading } from '../model/Quota';

export default class QuotaFormAbility extends FormExtensionAbility {
  onAddForm(want: Want): formBindingData.FormBindingData {
    const id = want.parameters?.[formInfo.FormParam.IDENTITY_KEY]?.toString() ?? '';
    if (!id || id === '0' || id === '-1') return cardData(new Reading('pair'));
    return cardData(Monitor.initialForm(this.context, id));
  }

  onUpdateForm(formId: string): void {
    Monitor.updateForm(this.context, formId);
  }

  onFormEvent(formId: string, message: string): void {
    Monitor.refresh(this.context, formId);
  }
}
