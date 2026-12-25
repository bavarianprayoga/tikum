import 'package:flutter/services.dart' show PlatformException;
import 'package:material_ui/material_ui.dart';

import '../api/media_uploader.dart';
import 'buttons.dart' show TikumTone;
import 'feedback.dart';
import 'icon.dart';

/// What [showPhotoSheet] was answered with.
enum PhotoChoice { camera, device, remove }

/// The sheet behind one photo (a session's cover, the profile photo): take
/// one, choose one, or remove the current one ([canRemove]). Null when
/// dismissed.
Future<PhotoChoice?> showPhotoSheet(
  BuildContext context, {
  required String title,
  required bool canRemove,
}) => showTikumSheet<PhotoChoice>(
  context,
  builder: (sheetContext) {
    void pop(PhotoChoice choice) => Navigator.of(sheetContext).pop(choice);
    return TikumSheet(
      title: title,
      children: [
        TikumSheetActionRow(
          icon: TikumIcons.camera,
          label: 'Take photo',
          onTap: () => pop(PhotoChoice.camera),
        ),
        TikumSheetActionRow(
          icon: TikumIcons.image,
          label: 'Choose a photo',
          onTap: () => pop(PhotoChoice.device),
        ),
        if (canRemove)
          TikumSheetActionRow(
            icon: TikumIcons.trash,
            label: 'Remove photo',
            tone: TikumTone.alert,
            onTap: () => pop(PhotoChoice.remove),
          ),
      ],
    );
  },
);

/// A photo from the camera, or from the device's photos, scaled down to
/// [maxWidth]; null when cancelled. A camera that can't be opened (none on
/// the device, or turned off by its owner) shows a toast.
Future<PickedImage?> pickPhoto(
  BuildContext context,
  MediaUploader uploader, {
  required bool camera,
  double maxWidth = photoMaxWidth,
}) async {
  if (!camera) return uploader.pickImage(maxWidth: maxWidth);
  try {
    return await uploader.pickImage(camera: true, maxWidth: maxWidth);
  } on PlatformException {
    if (context.mounted) {
      showTikumToast(context, "Couldn't open the camera. Choose a photo.");
    }
    return null;
  }
}
