import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:image_picker/image_picker.dart';
import '../core/mock/mock_data_config.dart';
import '../models/artist.dart';
import '../models/artist_dashboard/booking_request.dart';
import '../repositories/artist_dashboard_repository.dart';
import '../services/booking_sync_service.dart';
import '../services/chat_service.dart';
import '../theme/app_buttons.dart';
import '../theme/app_spacing.dart';
import '../widgets/app_underlined_field.dart';
import '../widgets/flash_snack_bar.dart';
import '../widgets/flash_switch.dart';
import '../widgets/guest_auth_prompt_bottom_sheet.dart';
import 'package:flash_ink/theme/app_icons.dart';

class CustomRequestScreen extends StatefulWidget {
  final Artist artist;
  final String? initialDescription;
  final String? initialPlacement;

  const CustomRequestScreen({
    super.key,
    required this.artist,
    this.initialDescription,
    this.initialPlacement,
  });

  @override
  State<CustomRequestScreen> createState() => _CustomRequestScreenState();
}

class _CustomRequestScreenState extends State<CustomRequestScreen> {
  late final TextEditingController _conceptController;
  final _budgetController = TextEditingController();

  final List<String> _placementOptions = [
    'Forearm',
    'Upper Arm',
    'Thigh',
    'Calf',
    'Back',
    'Chest',
    'Ribs',
    'Other',
  ];
  late String _selectedPlacement;

  final List<String> _sizeOptions = [
    'Small (2"-4")',
    'Medium (4"-7")',
    'Large (8"-12")',
    'Sleeve / Backpiece',
  ];
  String _selectedSize = 'Medium (4"-7")';

  bool _requestSilentAppointment = false;
  final List<({Uint8List bytes, String name})> _referenceImages = [];
  final _imagePicker = ImagePicker();
  bool _isSubmitting = false;

  Future<void> _pickReferenceImage() async {
    if (_referenceImages.length >= 3) return;
    try {
      final picked = await _imagePicker.pickImage(
        source: ImageSource.gallery,
        maxWidth: 2048,
        imageQuality: 85,
      );
      if (picked == null) return;
      final bytes = await picked.readAsBytes();
      if (!mounted) return;
      setState(() {
        _referenceImages.add((bytes: bytes, name: picked.name));
      });
    } catch (e) {
      if (!mounted) return;
      FlashSnackBar.showError(context, 'Could not pick reference image.');
    }
  }

  @override
  void initState() {
    super.initState();
    _conceptController = TextEditingController(text: widget.initialDescription ?? '');
    _selectedPlacement = (widget.initialPlacement != null && _placementOptions.contains(widget.initialPlacement))
        ? widget.initialPlacement!
        : 'Forearm';
  }

  @override
  void dispose() {
    _conceptController.dispose();
    _budgetController.dispose();
    super.dispose();
  }

  void _submitBrief() async {
    final authenticated = await GuestAuthPromptBottomSheet.ensureAuthenticated(
      context,
      actionType: AuthActionPromptType.customRequest,
    );
    if (!authenticated || !mounted) return;

    if (_conceptController.text.trim().isEmpty) {
      FlashSnackBar.showError(
        context,
        'Please describe your tattoo concept or idea.',
      );
      return;
    }

    setState(() {
      _isSubmitting = true;
    });

    // Simulate brief submission
    await Future.delayed(const Duration(milliseconds: 600));

    if (!mounted) return;

    final int estimatedPrice;
    final int requiredDeposit;
    switch (_selectedSize) {
      case 'Small (2"-4")':
        estimatedPrice = 220;
        requiredDeposit = 60;
        break;
      case 'Large (8"-12")':
        estimatedPrice = 550;
        requiredDeposit = 120;
        break;
      case 'Sleeve / Backpiece':
        estimatedPrice = 850;
        requiredDeposit = 200;
        break;
      default:
        estimatedPrice = 350;
        requiredDeposit = widget.artist.minDeposit > 0 ? widget.artist.minDeposit : 80;
    }

    final reqId = 'req_custom_${DateTime.now().millisecondsSinceEpoch}';
    final category = widget.artist.tags.isNotEmpty
        ? widget.artist.tags.first
        : 'Custom Design';
    var sketchImg = widget.artist.flashArtworks.isNotEmpty
        ? widget.artist.flashArtworks.first.imageUrl
        : 'assets/images/flash_traditional_panther.jpg';

    String clientId;
    String clientName = MockDataConfig.isEnabled ? '@alexrivers' : 'Client';
    try {
      final user = FirebaseAuth.instance.currentUser;
      clientId = user?.uid ?? BookingSyncService.resolveCurrentUid();
      // Privacy: custom requests happen before booking confirmation, so only
      // share the client's public @username (never their private real name).
      if (clientId.trim().isNotEmpty) {
        try {
          final userSnap = await FirebaseFirestore.instance
              .collection('users')
              .doc(clientId)
              .get();
          final storedUsername =
              (userSnap.data()?['username'] as String?)?.trim() ?? '';
          if (storedUsername.isNotEmpty) {
            clientName = storedUsername.startsWith('@')
                ? storedUsername
                : '@$storedUsername';
          }
        } catch (_) {}
      }
    } catch (_) {
      clientId = BookingSyncService.resolveCurrentUid();
    }

    final artistId = widget.artist.id.trim().isNotEmpty
        ? widget.artist.id.trim()
        : 'artist_unknown';

    final uploadedReferenceUrls = <String>[];
    if (_referenceImages.isNotEmpty) {
      try {
        for (int i = 0; i < _referenceImages.length; i++) {
          final uploadedUrl = await ChatService.uploadCustomRequestImage(
            userId: clientId,
            artistId: artistId,
            bytes: _referenceImages[i].bytes,
            fileName: _referenceImages[i].name,
          );
          uploadedReferenceUrls.add(uploadedUrl);
          if (i == 0) {
            sketchImg = uploadedUrl;
          }
        }
      } catch (_) {
        // Keep fallback sketchImg if Storage is unavailable in offline/mock mode.
      }
      if (!mounted) return;
    }
    final clientAvatar = await BookingSyncService.resolveCurrentUserPhotoUrl(
      uid: clientId,
    );
    if (!mounted) return;

    final newRequest = BookingRequest(
      id: reqId,
      clientId: clientId,
      artistId: artistId,
      clientName: clientName,
      clientAvatar: clientAvatar.isNotEmpty ? clientAvatar : null,
      timeAgo: 'Just now',
      conceptDescription: _conceptController.text.trim(),
      placement: _selectedPlacement,
      category: category,
      sketchImageUrl: sketchImg,
      referenceImageUrls: uploadedReferenceUrls,
      estimatedPrice: estimatedPrice,
      deposit: requiredDeposit,
      size: _selectedSize,
      isSilentAppointment: _requestSilentAppointment,
      artistName: widget.artist.name,
    );
    ArtistDashboardRepository.addPendingRequest(newRequest);

    // Anti-Spam Deposit Gate:
    // Direct messaging threads are NOT created on initial custom request submission.
    // A chat thread is provisioned only after the artist approves the brief and the
    // booking deposit is confirmed (`deposit_confirmed`).

    Navigator.pop(context, newRequest);
    FlashSnackBar.showSuccess(
      context,
      'Custom brief sent to ${widget.artist.name}! You will receive a response within 48 hours.',
      duration: const Duration(seconds: 4),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF121414),
      appBar: AppBar(
        backgroundColor: const Color(0xFF121414),
        elevation: 0,
        scrolledUnderElevation: 0,
        surfaceTintColor: Colors.transparent,
        systemOverlayStyle: const SystemUiOverlayStyle(
          statusBarColor: Colors.transparent,
          statusBarIconBrightness: Brightness.light,
        ),
        leading: IconButton(
          tooltip: 'Back',
          constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
          icon: const Icon(AppIcons.arrowBack, color: Color(0xFFF9FAFA)),
          onPressed: () => Navigator.pop(context),
        ),
        title: Text(
          'Custom Tattoo Brief',
          style: GoogleFonts.plusJakartaSans(
            color: const Color(0xFFF9FAFA),
            fontSize: 18,
            fontWeight: FontWeight.bold,
          ),
        ),
        centerTitle: true,
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          physics: const BouncingScrollPhysics(),
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.spaceLg, vertical: 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
                    // Artist Context Header
                    _buildArtistHeader(),
                    const SizedBox(height: 24),

                    // Section: Concept
                    _buildSectionTitle('1. YOUR TATTOO CONCEPT', 'Describe what you want tattooed, elements, mood, or story'),
                    const SizedBox(height: 10),
                    TextField(
                      controller: _conceptController,
                      maxLines: 4,
                      style: GoogleFonts.plusJakartaSans(color: const Color(0xFFF9FAFA), fontSize: 14),
                      decoration: AppInputDecoration.underlined(
                        hintText: 'e.g., A serpent coiled around Japanese peonies with geometric line accents...',
                      ),
                    ),
                    const SizedBox(height: 24),

                    // Section: Placement
                    _buildSectionTitle('2. PLACEMENT & LOCATION', 'Where on your body would you like this piece?'),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      runSpacing: 2,
                      children: _placementOptions.map((placement) {
                        final isSelected = _selectedPlacement == placement;
                        return ChoiceChip(
                          materialTapTargetSize: MaterialTapTargetSize.padded,
                          label: Text(placement),
                          selected: isSelected,
                          selectedColor: const Color(0xFF4D4530),
                          backgroundColor: const Color(0xFF1B1E1E),
                          labelStyle: GoogleFonts.plusJakartaSans(
                            color: isSelected ? const Color(0xFFEEC200) : const Color(0xFF919696),
                            fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                            fontSize: 12,
                          ),
                          side: BorderSide(
                            color: isSelected ? const Color(0xFFEEC200) : const Color(0xFF2E3333),
                          ),
                          onSelected: (selected) {
                            if (selected) {
                              setState(() {
                                _selectedPlacement = placement;
                              });
                            }
                          },
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 20),

                    // Section: Size
                    _buildSectionTitle('3. ESTIMATED SIZE', 'Approximate size dimensions for pricing and timing'),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      runSpacing: 2,
                      children: _sizeOptions.map((size) {
                        final isSelected = _selectedSize == size;
                        return ChoiceChip(
                          materialTapTargetSize: MaterialTapTargetSize.padded,
                          label: Text(size),
                          selected: isSelected,
                          selectedColor: const Color(0xFF4D4530),
                          backgroundColor: const Color(0xFF1B1E1E),
                          labelStyle: GoogleFonts.plusJakartaSans(
                            color: isSelected ? const Color(0xFFEEC200) : const Color(0xFF919696),
                            fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                            fontSize: 12,
                          ),
                          side: BorderSide(
                            color: isSelected ? const Color(0xFFEEC200) : const Color(0xFF2E3333),
                          ),
                          onSelected: (selected) {
                            if (selected) {
                              setState(() {
                                _selectedSize = size;
                              });
                            }
                          },
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 20),

                    // Section: Reference Images
                    _buildSectionTitle('4. REFERENCE IMAGES', 'Upload inspiration or placement photos (up to 3)'),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        for (int i = 0; i < 3; i++) ...[
                          if (i > 0) const SizedBox(width: 12),
                          Expanded(
                            child: Semantics(
                              button: true,
                              label: i < _referenceImages.length
                                  ? 'Remove reference image ${i + 1}'
                                  : 'Add reference image ${i + 1}',
                              child: GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onTap: () {
                                  if (i < _referenceImages.length) {
                                    setState(() {
                                      _referenceImages.removeAt(i);
                                    });
                                  } else {
                                    _pickReferenceImage();
                                  }
                                },
                                child: Container(
                                  height: 90,
                                decoration: BoxDecoration(
                                  color: const Color(0xFF1B1E1E),
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(
                                    color: i < _referenceImages.length
                                        ? const Color(0xFFEEC200).withAlpha(160)
                                        : const Color(0xFF2E3333),
                                    style: BorderStyle.solid,
                                  ),
                                ),
                                child: i < _referenceImages.length
                                    ? ClipRRect(
                                        borderRadius: BorderRadius.circular(11),
                                        child: Stack(
                                          fit: StackFit.expand,
                                          children: [
                                            Image.memory(
                                              _referenceImages[i].bytes,
                                              fit: BoxFit.cover,
                                            ),
                                            Positioned(
                                              top: 4,
                                              right: 4,
                                              child: Container(
                                                padding: const EdgeInsets.all(2),
                                                decoration: const BoxDecoration(
                                                  color: Colors.black54,
                                                  shape: BoxShape.circle,
                                                ),
                                                child: const Icon(
                                                  AppIcons.close,
                                                  size: 14,
                                                  color: Colors.white,
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                      )
                                    : Center(
                                        child: Column(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            const Icon(
                                              AppIcons.addPhoto,
                                              color: Color(0xFF6B7272),
                                              size: 24,
                                            ),
                                            const SizedBox(height: 4),
                                            Text(
                                              'Add Image',
                                              style: GoogleFonts.plusJakartaSans(
                                                color: const Color(0xFF6B7272),
                                                fontSize: 10,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 24),

                    // Section: Silent Appointment Toggle
                    MergeSemantics(
                      child: Container(
                        constraints: const BoxConstraints(minHeight: 48),
                        decoration: BoxDecoration(
                          color: const Color(0xFF1B1E1E),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: const Color(0xFF2E3333)),
                        ),
                        child: Material(
                          color: Colors.transparent,
                          child: InkWell(
                            borderRadius: BorderRadius.circular(12),
                            onTap: () {
                              setState(() {
                                _requestSilentAppointment =
                                    !_requestSilentAppointment;
                              });
                            },
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 10,
                              ),
                              child: Row(
                                children: [
                                  const Icon(AppIcons.volumeOff, color: Color(0xFFEEC200), size: 20),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          'Silent Appointment',
                                          style: GoogleFonts.plusJakartaSans(
                                            color: const Color(0xFFF9FAFA),
                                            fontSize: 13,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                        Text(
                                          'Minimal chatting, relaxed quiet session',
                                          style: GoogleFonts.plusJakartaSans(
                                            color: const Color(0xFF919696),
                                            fontSize: 11,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  FlashSwitch(
                                    value: _requestSilentAppointment,
                                    onChanged: (val) {
                                      setState(() {
                                        _requestSilentAppointment = val;
                                      });
                                    },
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 32),
                    // Submit Button (Inline, no gray bar)
                    AppButtons.primaryCTA(
                      onPressed: _isSubmitting ? null : _submitBrief,
                      text: 'Submit Custom Brief',
                      isLoading: _isSubmitting,
                      backgroundColor: const Color(0xFFEEC200),
                      foregroundColor: const Color(0xFF121414),
                      disabledBackgroundColor: const Color(0xFF4D4530),
                    ),
                    const SizedBox(height: 24),
                  ],
                ),
              ),
      ),
    );
  }

  Widget _buildArtistHeader() {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFF1B1E1E),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFF2E3333)),
      ),
      child: Row(
        children: [
          ClipOval(
            child: SizedBox(
              width: 44,
              height: 44,
              child: widget.artist.avatarUrl.startsWith('http')
                  ? Image.network(
                      widget.artist.avatarUrl,
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) => Container(
                        color: const Color(0xFF262929),
                        child: const Icon(AppIcons.personFilled, color: Color(0xFFEEC200), size: 22),
                      ),
                    )
                  : Image.asset(
                      widget.artist.avatarUrl,
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) => Container(
                        color: const Color(0xFF262929),
                        child: const Icon(AppIcons.personFilled, color: Color(0xFFEEC200), size: 22),
                      ),
                    ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Requesting from ${widget.artist.name}',
                  style: GoogleFonts.plusJakartaSans(
                    color: const Color(0xFFF9FAFA),
                    fontSize: 14,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '${widget.artist.location} • Min deposit \$${widget.artist.minDeposit}',
                  style: GoogleFonts.plusJakartaSans(
                    color: const Color(0xFF919696),
                    fontSize: 11,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSectionTitle(String title, String subtitle) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: GoogleFonts.plusJakartaSans(
            color: const Color(0xFFEEC200),
            fontSize: 12,
            fontWeight: FontWeight.bold,
            letterSpacing: 0.5,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          subtitle,
          style: GoogleFonts.plusJakartaSans(
            color: const Color(0xFF919696),
            fontSize: 11,
          ),
        ),
      ],
    );
  }
}
