import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flash_ink/core/mock/mock_data_config.dart';
import 'package:flash_ink/features/messages/domain/models/message_thread.dart';
import 'package:flash_ink/features/messages/presentation/screens/messages_screen.dart';
import 'package:flash_ink/features/referrals/domain/models/client_referral_summary.dart';
import 'package:flash_ink/features/referrals/presentation/screens/client_referral_hub_screen.dart';
import 'package:flash_ink/models/artist.dart';
import 'package:flash_ink/screens/account_creation_screen.dart';
import 'package:flash_ink/screens/booking/widgets/booking_step_payment.dart';
import 'package:flash_ink/services/auth_service.dart';
import 'package:flash_ink/services/booking_sync_service.dart';
import 'package:flash_ink/theme/app_theme.dart';
import 'package:flash_ink/theme/app_icons.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  MockDataConfig.debugOverride = true;
  BookingSyncService.enableCloudWrites = false;

  runApp(const ProviderScope(child: ReferralsPreviewApp()));
}

class _PreviewNoOpAuthService extends AuthService {}

class ReferralsPreviewApp extends StatefulWidget {
  const ReferralsPreviewApp({super.key});

  @override
  State<ReferralsPreviewApp> createState() => _ReferralsPreviewAppState();
}

class _ReferralsPreviewAppState extends State<ReferralsPreviewApp> {
  int _activeTab = 0;
  bool _deepLinkSignup = true;
  int _checkoutCredits = 2;

  static const _demoSummary = ClientReferralSummary(
    referralCode: 'MAYA-84',
    inviteUrl: 'https://flash.ink/i/maya-84',
    freeBookingsRemaining: 2,
    invites: [
      ClientReferralInvite(
        id: 'inv_1',
        inviteeLabel: 'Elena R.',
        initials: 'ER',
        subtitle: 'Joined Dec 6',
        earnedCredit: true,
      ),
      ClientReferralInvite(
        id: 'inv_2',
        inviteeLabel: 'Marcus T.',
        initials: 'MT',
        subtitle: 'Invite sent Dec 8',
        earnedCredit: false,
      ),
    ],
  );

  static const _demoFlash = FlashArtwork(
    id: 'flash_preview_moth',
    artistId: 'artist_preview_1',
    artistName: 'OddMaree',
    title: 'Botanical Moth',
    imageUrl: 'assets/images/flash_traditional_panther.jpg',
    price: 240,
    deposit: 60,
    estimatedTime: '2.0 hrs',
    location: 'Left Forearm',
    status: FlashStatus.available,
  );

  MessageThread _buildDemoThread() {
    final now = DateTime.now();
    return MessageThread(
      id: 'thread_preview_referral',
      artistId: 'artist_preview_1',
      clientId: 'client_preview_1',
      clientName: 'Maya Lin',
      artistName: 'OddMaree',
      artistAvatar: '',
      studioName: 'Burnside Ink, Portland',
      lastMessage: 'Hey! Thanks for claiming Botanical Moth.',
      lastMessageTime: now,
      flashTitleContext: 'Botanical Moth',
      messages: [
        ChatMessage(
          id: 'msg_receipt_preview',
          senderId: 'client_preview_1',
          senderName: 'Maya Lin',
          text: 'Deposit confirmed',
          timestamp: now.subtract(const Duration(minutes: 2)),
          isFromArtist: false,
          type: ChatMessageType.receipt,
          receiptAmount: 60,
          appointmentDate: now.add(const Duration(days: 8)),
          appointmentTimeSlot: '2:00 PM',
          appointmentDurationMinutes: 120,
          artistName: 'OddMaree',
          studioLocation: 'Burnside Ink, Portland',
          flashTitle: 'Botanical Moth',
          placement: 'Left Forearm',
        ),
        ChatMessage(
          id: 'msg_welcome_preview',
          senderId: 'artist_preview_1',
          senderName: 'OddMaree',
          text:
              'Hey! Thanks for claiming Botanical Moth. Your spot is locked in. Message me here anytime if you have sizing or prep questions.',
          timestamp: now.subtract(const Duration(minutes: 1)),
          isFromArtist: true,
          type: ChatMessageType.text,
        ),
      ],
    );
  }

  Widget _buildActiveScreen() {
    switch (_activeTab) {
      case 0:
        return MessagesScreen(
          mockThreads: [_buildDemoThread()],
          isArtistView: false,
          referralSummaryOverride: _demoSummary,
        );
      case 1:
        return const ClientReferralHubScreen(summaryOverride: _demoSummary);
      case 2:
        return Column(
          children: [
            _buildModeToggleBar(
              label: 'Sign-up entry:',
              options: const ['Deep link', 'Manual code'],
              selectedIndex: _deepLinkSignup ? 0 : 1,
              onSelect: (idx) => setState(() => _deepLinkSignup = idx == 0),
            ),
            Expanded(
              child: AccountCreationScreen(
                key: ValueKey('signup_${_deepLinkSignup ? 'dl' : 'manual'}'),
                role: 'client',
                authService: _PreviewNoOpAuthService(),
                initialReferralCode: _deepLinkSignup ? 'MAYA-84' : null,
                initialReferrerLabel:
                    _deepLinkSignup ? 'Maya (@maya_ink)' : null,
              ),
            ),
          ],
        );
      case 3:
      default:
        return Scaffold(
          backgroundColor: AppTheme.onyxBackground,
          appBar: AppBar(
            backgroundColor: AppTheme.onyxBackground,
            elevation: 0,
            title: const Text(
              'Checkout Credit Preview',
              style: TextStyle(color: AppTheme.textPrimary, fontSize: 17),
            ),
          ),
          body: Column(
            children: [
              _buildModeToggleBar(
                label: 'Free bookings:',
                options: const ['2 credits', '0 credits'],
                selectedIndex: _checkoutCredits > 0 ? 0 : 1,
                onSelect: (idx) =>
                    setState(() => _checkoutCredits = idx == 0 ? 2 : 0),
              ),
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(16),
                  child: BookingStepPayment(
                    flash: _demoFlash,
                    artistName: 'OddMaree',
                    artistLocation: 'Burnside Ink, Portland',
                    formattedDate: 'Thu, Dec 17',
                    selectedTimeSlot: '2:00 PM',
                    selectedPlacement: 'Left Forearm',
                    isSilentSession: false,
                    freeBookingsRemaining: _checkoutCredits,
                    standardPlatformFeeDollars: 12,
                  ),
                ),
              ),
            ],
          ),
        );
    }
  }

  Widget _buildModeToggleBar({
    required String label,
    required List<String> options,
    required int selectedIndex,
    required ValueChanged<int> onSelect,
  }) {
    return Container(
      width: double.infinity,
      color: AppTheme.onyxSurface,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: SafeArea(
        bottom: false,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              label,
              style: const TextStyle(
                color: AppTheme.navInactive,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
            SegmentedButton<int>(
              segments: List.generate(
                options.length,
                (i) => ButtonSegment<int>(
                  value: i,
                  label: Text(options[i], style: const TextStyle(fontSize: 12)),
                ),
              ),
              selected: {selectedIndex},
              onSelectionChanged: (set) => onSelect(set.first),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: AppTheme.darkTheme(),
      home: Scaffold(
        backgroundColor: AppTheme.onyxBackground,
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 430),
            child: _buildActiveScreen(),
          ),
        ),
        bottomNavigationBar: NavigationBar(
          backgroundColor: AppTheme.onyxSurface,
          indicatorColor: AppTheme.goldContainer,
          selectedIndex: _activeTab,
          onDestinationSelected: (idx) => setState(() => _activeTab = idx),
          destinations: const [
            NavigationDestination(
              icon: Icon(AppIcons.chat),
              selectedIcon: Icon(AppIcons.chatFilled, color: AppTheme.gold),
              label: 'Messages',
            ),
            NavigationDestination(
              icon: Icon(AppIcons.giftCard),
              selectedIcon: Icon(AppIcons.giftCardFilled, color: AppTheme.gold),
              label: 'Hub',
            ),
            NavigationDestination(
              icon: Icon(AppIcons.personAdd),
              selectedIcon: Icon(AppIcons.personAdd, color: AppTheme.gold),
              label: 'Sign-Up',
            ),
            NavigationDestination(
              icon: Icon(AppIcons.receipt),
              selectedIcon: Icon(AppIcons.receiptFilled, color: AppTheme.gold),
              label: 'Checkout',
            ),
          ],
        ),
      ),
    );
  }
}
