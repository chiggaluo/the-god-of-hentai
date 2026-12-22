import 'dart:typed_data';

import 'package:file_picker/file_picker.dart' as fp;
export 'package:file_picker/file_picker.dart'
    show FileType, PlatformFile, FilePickerStatus;

/// 旧版 file_picker 8.x 的调用外观，内部转发到 file_picker 13 的静态 API。
class FilePickerResult {
  const FilePickerResult(this.files);

  final List<fp.PlatformFile> files;

  List<String?> get paths => files.map((f) => f.path).toList();
  List<String> get names => files.map((f) => f.name).toList();
}

class _FilePickerCompat {
  Future<FilePickerResult?> pickFiles({
    String? dialogTitle,
    fp.FileType type = fp.FileType.any,
    List<String>? allowedExtensions,
    bool allowMultiple = false,
    bool withData = false,
  }) async {
    if (allowMultiple) {
      final list = await fp.FilePicker.pickFiles(
        dialogTitle: dialogTitle,
        type: type,
        allowedExtensions: allowedExtensions,
      );
      if (list.isEmpty) return null;
      return FilePickerResult(list);
    }
    final single = await fp.FilePicker.pickFile(
      dialogTitle: dialogTitle,
      type: type,
      allowedExtensions: allowedExtensions,
    );
    if (single == null) return null;
    return FilePickerResult([single]);
  }

  Future<String?> getDirectoryPath({String? dialogTitle}) {
    return fp.FilePicker.getDirectoryPath(dialogTitle: dialogTitle);
  }

  Future<String?> saveFile({
    String? dialogTitle,
    String? fileName,
    fp.FileType type = fp.FileType.any,
    List<String>? allowedExtensions,
    Uint8List? bytes,
  }) async {
    final uri = await fp.FilePicker.saveFile(
      dialogTitle: dialogTitle,
      fileName: fileName ?? 'untitled',
      type: type,
      allowedExtensions: allowedExtensions,
      bytes: bytes ?? Uint8List(0),
    );
    if (uri == null) return null;
    return uri.scheme == 'file' ? uri.toFilePath() : uri.toString();
  }
}

class FilePicker {
  static final platform = _FilePickerCompat();
}