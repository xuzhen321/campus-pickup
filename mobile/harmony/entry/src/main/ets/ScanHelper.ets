import { abilityAccessCtrl, common, Permissions } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { scanBarcode } from '@kit.ScanKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { photoAccessHelper } from '@kit.MediaLibraryKit';

// 打开扫码界面并返回识别到的码值：
//   返回 ''   —— 没有相机权限
//   返回 null —— 用户取消或扫码失败
//   返回 其它 —— 识别到的条码/二维码内容
export async function scanParcelCode(context: common.UIAbilityContext): Promise<string | null> {
  try {
    const permissions: Permissions[] = ['ohos.permission.CAMERA'];
    const atManager = abilityAccessCtrl.createAtManager();
    const granted = await atManager.requestPermissionsFromUser(context, permissions);
    if (granted.authResults.length === 0 || granted.authResults[0] !== 0) return '';
  } catch (_) {
    return '';
  }
  return new Promise<string | null>((resolve: (value: string | null) => void) => {
    try {
      scanBarcode.startScanForResult(context, (error: BusinessError, result: scanBarcode.ScanResult) => {
        if (error) {
          resolve(null);
          return;
        }
        resolve(result.originalValue);
      });
    } catch (_) {
      resolve(null);
    }
  });
}

// 让用户从相册选一张面单/取件通知照片，返回图片 uri；取消返回 ''
export async function pickParcelPhoto(context: common.UIAbilityContext): Promise<string> {
  try {
    const picker = new photoAccessHelper.PhotoViewPicker();
    const options: photoAccessHelper.PhotoSelectOptions = {
      MIMEType: photoAccessHelper.PhotoViewMIMETypes.IMAGE_TYPE,
      maxSelectNumber: 1
    };
    const result = await picker.select(options);
    if (!result || !result.photoUris || result.photoUris.length === 0) return '';
    return result.photoUris[0];
  } catch (_) {
    return '';
  }
}

// 把图片 uri 读成二进制，供上传识别使用
export async function readImageBytes(uri: string): Promise<ArrayBuffer> {
  const file = fs.openSync(uri, fs.OpenMode.READ_ONLY);
  try {
    const stat = fs.statSync(file.fd);
    const buffer = new ArrayBuffer(stat.size);
    fs.readSync(file.fd, buffer);
    return buffer;
  } finally {
    fs.closeSync(file);
  }
}
