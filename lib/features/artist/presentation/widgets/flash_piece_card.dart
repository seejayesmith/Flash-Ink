import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import '../../../../theme/app_radius.dart';
import '../../../../theme/app_spacing.dart';
import '../../../../theme/app_theme.dart';
import '../../../../theme/app_typography.dart';
import '../../../../widgets/flash_status_badge.dart';
import '../../domain/models/artist_profile.dart';
import 'package:flash_ink/theme/app_icons.dart';

/// Renders an individual flash artwork card with graceful caching,
/// onyx placeholder shimmer, and structured placement/size/deposit metadata.
class FlashPieceCard extends StatelessWidget {
  final FlashPiece piece;
  final VoidCallback? onTap;

  const FlashPieceCard({
    super.key,
    required this.piece,
    this.onTap,
  });

  bool get _isNetwork =>
      piece.imageUrl.startsWith('http://') ||
      piece.imageUrl.startsWith('https://');

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label:
          '${piece.title}, ${piece.location}, ${piece.size}, deposit \$${piece.deposit}',
      child: Material(
        color: Colors.transparent,
        child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadius.radiusMd),
        child: Ink(
          decoration: BoxDecoration(
            color: AppTheme.cardBackground,
            borderRadius: BorderRadius.circular(AppRadius.radiusMd),
            border: Border.all(
              color: AppTheme.cardBorder,
              width: 1.2,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withAlpha(90),
                blurRadius: 8,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Artwork Image: Dominant visual focal point
              Expanded(
                flex: 12,
                child: ClipRRect(
                  borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(AppRadius.radiusMd - 1.2),
                  ),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      _buildImage(),
                      if (_shouldShowBadge)
                        Positioned(
                          top: 8,
                          left: 8,
                          child: _buildBadge(),
                        ),
                    ],
                  ),
                ),
              ),

              // Metadata Section: Evenly spaced details underneath
              Expanded(
                flex: 7,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpacing.spaceSm - 2,
                    AppSpacing.spaceXs,
                    AppSpacing.spaceSm - 2,
                    AppSpacing.spaceSm - 2,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        piece.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTypography.bodySmallBold.copyWith(
                          color: AppTheme.textPrimary,
                          fontSize: 13,
                          height: 1.25,
                        ),
                      ),
                      _buildMetaRow('Placement:', piece.location),
                      _buildMetaRow('Size:', piece.size),
                      _buildMetaRow(
                        'Deposit:',
                        '\$${piece.deposit}',
                        valueColor: AppTheme.success,
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
  }

  Widget _buildImage() {
    if (piece.imageUrl.isEmpty) {
      return _buildErrorPlaceholder();
    }

    if (_isNetwork) {
      return CachedNetworkImage(
        imageUrl: piece.imageUrl,
        width: double.infinity,
        height: double.infinity,
        fit: BoxFit.cover,
        placeholder: (context, url) => _buildShimmerPlaceholder(),
        errorWidget: (context, url, error) => _buildErrorPlaceholder(),
      );
    }

    return Image.asset(
      piece.imageUrl,
      width: double.infinity,
      height: double.infinity,
      fit: BoxFit.cover,
      errorBuilder: (context, error, stackTrace) => _buildErrorPlaceholder(),
    );
  }

  Widget _buildShimmerPlaceholder() {
    return Container(
      color: AppTheme.shimmerBase,
      child: const Center(
        child: SizedBox(
          width: 20,
          height: 20,
          child: CircularProgressIndicator(
            strokeWidth: 2,
            valueColor: AlwaysStoppedAnimation<Color>(AppTheme.goldBorder),
          ),
        ),
      ),
    );
  }

  Widget _buildErrorPlaceholder() {
    return Container(
      decoration: const BoxDecoration(
        color: AppTheme.shimmerBase,
      ),
      child: const Center(
        child: Icon(
          AppIcons.draw,
          color: AppTheme.navInactiveAlt,
          size: 26,
        ),
      ),
    );
  }

  bool get _shouldShowBadge => FlashStatusBadge.shouldShow(
        isClaimed: piece.isClaimed,
        isExclusive: piece.isExclusive,
      );

  Widget _buildBadge() {
    return FlashStatusBadge(
      isClaimed: piece.isClaimed,
      isExclusive: piece.isExclusive,
      compact: true,
      showIcon: piece.isClaimed,
      translucent: true,
    );
  }

  Widget _buildMetaRow(
    String label,
    String value, {
    Color valueColor = AppTheme.textPrimary,
  }) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(
          label,
          style: AppTypography.label.copyWith(
            color: AppTheme.navInactive,
            fontSize: 11,
            height: 1.2,
            fontWeight: FontWeight.w500,
          ),
        ),
        const SizedBox(width: 4),
        Flexible(
          child: Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.right,
            style: AppTypography.labelBold.copyWith(
              color: valueColor,
              fontSize: 11,
              height: 1.2,
            ),
          ),
        ),
      ],
    );
  }
}
