import 'package:budget/database/tables.dart';
import 'package:budget/functions.dart';
import 'package:budget/struct/settings.dart';
import 'package:budget/struct/syncClient.dart';
import 'package:budget/widgets/globalSnackbar.dart';
import 'package:budget/widgets/openPopup.dart';
import 'package:budget/widgets/openSnackbar.dart';
import 'package:budget/widgets/settingsContainers.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';
import 'dart:convert';
import 'dart:io';

/// Kerb: true for a complete Cashew database. SQLite's header gives the page
/// size and count, so a half-downloaded file is caught as well.
bool isWholeDatabase(Uint8List bytes) {
  const String magic = "SQLite format 3\u0000";
  if (bytes.length < 100 ||
      String.fromCharCodes(bytes, 0, magic.length) != magic) return false;
  final ByteData header = ByteData.sublistView(bytes, 0, 100);
  final int pageSize = header.getUint16(16) == 1 ? 65536 : header.getUint16(16);
  // The page count can only be trusted when these two counters match.
  if (header.getUint32(24) == header.getUint32(92) &&
      bytes.length < pageSize * header.getUint32(28)) return false;
  // The table list is stored as text from the first page on.
  final String text = latin1.decode(bytes);
  return ["transactions", "categories", "wallets", "app_settings"]
      .every((t) => text.contains('CREATE TABLE "$t"') ||
          text.contains('CREATE TABLE $t'));
}

Future<String?> importDBFileFromDevice(BuildContext context) async {
  // Avoid using a file filter: PlatformException(FilePicker, Unsupported filter....
  FilePickerResult? result = await FilePicker.platform.pickFiles();
  if (result == null) {
    openSnackbar(SnackbarMessage(
      title: "error-importing".tr(),
      description: "no-file-selected".tr(),
      icon: appStateSettings["outlinedIcons"]
          ? Icons.warning_outlined
          : Icons.warning_rounded,
    ));
    return null;
  }

  final Uint8List fileBytes = kIsWeb
      ? result.files.single.bytes!
      : await File(result.files.single.path ?? "").readAsBytes();
  // Kerb: the chosen file replaces everything on the next launch, so one that
  // isn't a backup is refused instead of only warned about.
  if (!isWholeDatabase(fileBytes)) {
    openSnackbar(SnackbarMessage(
      title: "That isn't a Kerb backup",
      description: "Nothing was changed. Pick a file you saved from Kerb",
      icon: appStateSettings["outlinedIcons"]
          ? Icons.warning_outlined
          : Icons.warning_rounded,
    ));
    return null;
  }

  await cancelAndPreventSyncOperation();
  await overwriteDefaultDB(fileBytes);
  await resetLanguageToSystem(context);
  await updateSettings("databaseJustImported", true,
      pagesNeedingRefresh: [], updateGlobalState: false);
  return result.files.single.name;
}

Future importDB(BuildContext context, {ignoreOverwriteWarning = false}) async {
  dynamic result = ignoreOverwriteWarning == true
      ? true
      : await openPopup(
          context,
          icon: appStateSettings["outlinedIcons"]
              ? Icons.warning_outlined
              : Icons.warning_rounded,
          title: "data-overwrite-warning".tr(),
          description: "data-overwrite-warning-description".tr(),
          onCancel: () {
            popRoute(context, false);
          },
          onCancelLabel: "cancel".tr(),
          onSubmit: () {
            popRoute(context, true);
          },
          onSubmitLabel: "ok".tr(),
        );
  if (result == true) {
    await openPopup(
      context,
      icon: appStateSettings["outlinedIcons"]
          ? Icons.file_open_outlined
          : Icons.file_open_rounded,
      title: "select-backup-file".tr(),
      description: "select-backup-file-description".tr(),
      onSubmit: () {
        popRoute(context);
      },
      onSubmitLabel: "ok".tr(),
    );
    await openLoadingPopupTryCatch(
      () async {
        return await importDBFileFromDevice(context);
      },
      onSuccess: (result) {
        if (result != null)
          restartAppPopup(
            context,
            description: kIsWeb
                ? "refresh-required-to-load-backup".tr()
                : "restart-required-to-load-backup".tr(),
            // codeBlock: result.toString(),
          );
      },
    );
  }
}

class ImportDB extends StatelessWidget {
  const ImportDB({super.key});

  @override
  Widget build(BuildContext context) {
    return SettingsContainer(
      onTap: () async {
        await importDB(context);
      },
      // Kerb: plain words.
      title: "Restore a backup",
      description: "Swaps everything in Kerb for a file you saved",
      icon: appStateSettings["outlinedIcons"]
          ? Icons.download_outlined
          : Icons.download_rounded,
    );
  }
}
