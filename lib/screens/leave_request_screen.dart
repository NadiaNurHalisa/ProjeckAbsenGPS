import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../models/leave_request.dart';
import '../services/leave_request_service.dart';

class LeaveRequestScreen extends StatefulWidget {
  final String employeeId;
  final String employeeName;

  const LeaveRequestScreen({
    super.key,
    this.employeeId = '',
    this.employeeName = '',
  });

  @override
  State<LeaveRequestScreen> createState() => _LeaveRequestScreenState();
}

class _LeaveRequestScreenState extends State<LeaveRequestScreen> {
  static const _maxAttachmentBytes = 2 * 1024 * 1024;
  static const _orange = Color(0xFF1976D2);

  final _formKey = GlobalKey<FormState>();
  final _reasonController = TextEditingController();
  final _detailsController = TextEditingController();
  final _dateFormat = DateFormat('dd MMMM yyyy');

  String? _reason;
  DateTime? _startDate;
  DateTime? _endDate;
  PlatformFile? _attachment;
  List<LeaveRequest> _requests = [];
  bool _isLoading = true;
  bool _isSaving = false;
  String? _loadError;

  @override
  void initState() {
    super.initState();
    _loadRequests();
  }

  Future<void> _loadRequests() async {
    try {
      final requests = await LeaveRequestService.getAll();
      if (!mounted) return;
      setState(() {
        _requests = requests;
        _loadError = null;
        _isLoading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loadError = 'Gagal memuat riwayat izin: $error';
        _isLoading = false;
      });
    }
  }

  Future<void> _selectDate({required bool isStartDate}) async {
    final now = DateTime.now();
    final currentDate = isStartDate ? _startDate : _endDate;
    final picked = await showDatePicker(
      context: context,
      initialDate: currentDate ?? _startDate ?? now,
      firstDate: DateTime(now.year - 1),
      lastDate: DateTime(now.year + 5),
    );
    if (picked == null || !mounted) return;

    setState(() {
      if (isStartDate) {
        _startDate = picked;
        if (_endDate != null && _endDate!.isBefore(picked)) {
          _endDate = picked;
        }
      } else {
        _endDate = picked;
      }
    });
  }

  Future<void> _pickAttachment() async {
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['pdf', 'jpg', 'jpeg', 'png'],
        withData: true,
      );
      if (result == null || result.files.isEmpty || !mounted) return;

      final file = result.files.single;
      if (file.bytes == null) {
        throw StateError('File tidak dapat dibaca. Silakan pilih ulang.');
      }
      if (file.size > _maxAttachmentBytes) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Ukuran surat maksimal 2 MB.'),
          ),
        );
        return;
      }

      final extension = (file.extension ?? '').toLowerCase();
      if (!const {'pdf', 'jpg', 'jpeg', 'png'}.contains(extension)) {
        throw const FormatException('Format file harus PDF, JPG, atau PNG.');
      }
      setState(() => _attachment = file);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal memilih surat: $error')),
      );
    }
  }

  Future<void> _submitRequest() async {
    if (!_formKey.currentState!.validate()) return;
    if (_startDate == null || _endDate == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text('Pilih tanggal mulai dan tanggal selesai.')),
      );
      return;
    }

    setState(() => _isSaving = true);
    try {
      final now = DateTime.now();
      final fileBytes = _attachment?.bytes;
      final request = LeaveRequest(
        id: now.microsecondsSinceEpoch.toString(),
        reason: _reason == 'Lainnya' ? _reasonController.text.trim() : _reason!,
        details: _detailsController.text.trim(),
        startDate: _startDate!.toIso8601String(),
        endDate: _endDate!.toIso8601String(),
        createdAt: now.toIso8601String(),
        attachmentName: _attachment?.name,
        attachmentMimeType: _attachment == null
            ? null
            : _attachment!.extension?.toLowerCase() == 'pdf'
                ? 'application/pdf'
                : 'image/${_attachment!.extension!.toLowerCase() == 'jpg' ? 'jpeg' : _attachment!.extension!.toLowerCase()}',
        attachmentBase64: fileBytes == null ? null : base64Encode(fileBytes),
        employeeId: widget.employeeId,
        employeeName: widget.employeeName,
        status: 'Menunggu',
      );
      await LeaveRequestService.save(request);
      if (!mounted) return;
      _reasonController.clear();
      _detailsController.clear();
      setState(() {
        _reason = null;
        _startDate = null;
        _endDate = null;
        _attachment = null;
        _requests = [request, ..._requests];
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Pengajuan tersimpan di perangkat/browser ini.'),
          backgroundColor: Color(0xFF00897B),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal menyimpan pengajuan: $error')),
      );
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  @override
  void dispose() {
    _reasonController.dispose();
    _detailsController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF6F7FB),
      appBar: AppBar(
        title: const Text('Pengajuan Izin'),
        backgroundColor: Colors.white,
        foregroundColor: const Color(0xFF1E293B),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: const Color(0xFFE3F2FD),
              borderRadius: BorderRadius.circular(14),
            ),
            child: const Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.info_outline, color: _orange),
                SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Pengajuan tersimpan hanya di perangkat/browser ini dan belum terkirim ke admin.',
                    style: TextStyle(fontSize: 12.5),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          Card(
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(18),
            ),
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Form(
                key: _formKey,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Text(
                      'Buat pengajuan',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                        color: Color(0xFF1E293B),
                      ),
                    ),
                    const SizedBox(height: 16),
                    DropdownButtonFormField<String>(
                      initialValue: _reason,
                      decoration: const InputDecoration(
                        labelText: 'Jenis izin',
                        border: OutlineInputBorder(),
                        prefixIcon: Icon(Icons.category_outlined),
                      ),
                      items: const [
                        DropdownMenuItem(value: 'Sakit', child: Text('Sakit')),
                        DropdownMenuItem(
                          value: 'Keperluan keluarga',
                          child: Text('Keperluan keluarga'),
                        ),
                        DropdownMenuItem(
                          value: 'Keperluan pribadi',
                          child: Text('Keperluan pribadi'),
                        ),
                        DropdownMenuItem(value: 'Cuti', child: Text('Cuti')),
                        DropdownMenuItem(
                          value: 'Lainnya',
                          child: Text('Lainnya (isi manual)'),
                        ),
                      ],
                      onChanged: (value) => setState(() => _reason = value),
                      validator: (value) =>
                          value == null ? 'Pilih jenis izin.' : null,
                    ),
                    if (_reason == 'Lainnya') ...[
                      const SizedBox(height: 14),
                      TextFormField(
                        controller: _reasonController,
                        maxLength: 80,
                        decoration: const InputDecoration(
                          labelText: 'Jenis izin lainnya',
                          hintText: 'Isi jenis izin secara manual',
                          border: OutlineInputBorder(),
                          prefixIcon: Icon(Icons.edit_note_rounded),
                        ),
                        validator: (value) =>
                            value == null || value.trim().isEmpty
                                ? 'Jenis izin wajib diisi.'
                                : null,
                      ),
                    ],
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Expanded(
                          child: _dateButton(
                            label: 'Tanggal mulai',
                            date: _startDate,
                            onPressed: () => _selectDate(isStartDate: true),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: _dateButton(
                            label: 'Tanggal selesai',
                            date: _endDate,
                            onPressed: () => _selectDate(isStartDate: false),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    TextFormField(
                      controller: _detailsController,
                      minLines: 3,
                      maxLines: 5,
                      maxLength: 500,
                      decoration: const InputDecoration(
                        labelText: 'Keterangan',
                        hintText: 'Tuliskan alasan atau keterangan izin',
                        alignLabelWithHint: true,
                        border: OutlineInputBorder(),
                        prefixIcon: Icon(Icons.notes_rounded),
                      ),
                      validator: (value) =>
                          value == null || value.trim().isEmpty
                              ? 'Keterangan wajib diisi.'
                              : null,
                    ),
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      onPressed: _isSaving ? null : _pickAttachment,
                      icon: const Icon(Icons.upload_file_rounded),
                      label: Text(
                        _attachment == null
                            ? 'Unggah surat (PDF/JPG/PNG)'
                            : _attachment!.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: _orange,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                      ),
                    ),
                    const Padding(
                      padding: EdgeInsets.only(top: 6),
                      child: Text(
                        'Lampiran opsional, maksimal 2 MB.',
                        style: TextStyle(color: Colors.black54, fontSize: 11),
                      ),
                    ),
                    const SizedBox(height: 16),
                    FilledButton.icon(
                      onPressed: _isSaving ? null : _submitRequest,
                      icon: _isSaving
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.send_rounded),
                      label:
                          Text(_isSaving ? 'Menyimpan...' : 'Simpan Pengajuan'),
                      style: FilledButton.styleFrom(
                        backgroundColor: _orange,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 22),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text(
                'Riwayat pengajuan',
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.bold,
                  color: Color(0xFF1E293B),
                ),
              ),
              Text(
                '${_requests.length} pengajuan',
                style: const TextStyle(
                  color: _orange,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (_isLoading)
            const Center(child: CircularProgressIndicator())
          else if (_loadError != null)
            Text(_loadError!, style: const TextStyle(color: Colors.red))
          else if (_requests.isEmpty)
            const Padding(
              padding: EdgeInsets.all(20),
              child: Text(
                'Belum ada pengajuan izin.',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.black54),
              ),
            )
          else
            ..._requests.map(_requestCard),
        ],
      ),
    );
  }

  Widget _dateButton({
    required String label,
    required DateTime? date,
    required VoidCallback onPressed,
  }) {
    return OutlinedButton(
      onPressed: _isSaving ? null : onPressed,
      style: OutlinedButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 13),
        alignment: Alignment.centerLeft,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: const TextStyle(fontSize: 11)),
          const SizedBox(height: 4),
          Text(
            date == null ? 'Pilih tanggal' : _dateFormat.format(date),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
          ),
        ],
      ),
    );
  }

  Widget _requestCard(LeaveRequest request) {
    final startDate = DateTime.parse(request.startDate);
    final endDate = DateTime.parse(request.endDate);
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      elevation: 0,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      child: ListTile(
        leading: const CircleAvatar(
          backgroundColor: Color(0xFFE3F2FD),
          child: Icon(Icons.event_note_rounded, color: _orange),
        ),
        title: Text(
          request.reason,
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
        subtitle: Padding(
          padding: const EdgeInsets.only(top: 5),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                startDate == endDate
                    ? _dateFormat.format(startDate)
                    : '${_dateFormat.format(startDate)} - ${_dateFormat.format(endDate)}',
              ),
              const SizedBox(height: 3),
              Text(
                request.details,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              if (request.attachmentName != null) ...[
                const SizedBox(height: 5),
                Row(
                  children: [
                    const Icon(Icons.attach_file, size: 15),
                    const SizedBox(width: 3),
                    Expanded(
                      child: Text(
                        request.attachmentName!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 5),
              const Text(
                'Tersimpan lokal • Belum dikirim',
                style: TextStyle(
                  color: Color(0xFF8A5A00),
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
        isThreeLine: true,
      ),
    );
  }
}
