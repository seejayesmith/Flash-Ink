import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../services/google_places_service.dart';
import 'package:flash_ink/theme/app_icons.dart';

/// Renders either a bundled asset image or a remote network image
/// with uniform disk caching, loading, and error fallback behaviors.
class FlashImage extends StatelessWidget {
  final String urlOrPath;
  final BoxFit fit;
  final double? width;
  final double? height;
  final Widget? placeholder;
  final Widget? errorWidget;
  final Color? color;
  final BlendMode? colorBlendMode;

  const FlashImage({
    super.key,
    required this.urlOrPath,
    this.fit = BoxFit.cover,
    this.width,
    this.height,
    this.placeholder,
    this.errorWidget,
    this.color,
    this.colorBlendMode,
  });

  bool get _isNetwork =>
      urlOrPath.startsWith('http://') || urlOrPath.startsWith('https://');

  /// Computes a canonical cache key for Google Places photo URLs so that
  /// differences in API keys or `maxWidthPx` query parameters still share
  /// the same disk-cached image instead of re-billing the Places Photo API.
  static String? computeCacheKey(String url) {
    final uri = Uri.tryParse(url.trim());
    if (uri == null || !uri.hasScheme) return null;

    if (uri.host == 'places.googleapis.com' && uri.path.endsWith('/media')) {
      return 'places_photo:${uri.path}';
    }

    if (uri.host == 'maps.googleapis.com' &&
        uri.path == '/maps/api/place/photo') {
      final ref =
          (uri.queryParameters['photo_reference'] ??
                  uri.queryParameters['photoreference'] ??
                  '')
              .trim();
      if (ref.isNotEmpty) {
        return 'places_photo_legacy:$ref';
      }
    }

    return null;
  }

  @override
  Widget build(BuildContext context) {
    if (urlOrPath.isEmpty) {
      return _buildErrorPlaceholder();
    }

    final targetCacheWidth = (width != null && width!.isFinite)
        ? (width! * 2.5).round().clamp(200, 1200)
        : 800;

    if (_isNetwork) {
      final placesHeaders =
          GooglePlacesService.isGooglePlacesPhotoUrl(urlOrPath)
          ? GooglePlacesService.platformRestrictionHeaders()
          : null;
      final isWidgetTest = WidgetsBinding.instance.runtimeType
          .toString()
          .contains('Test');
      if (isWidgetTest) {
        return Image.network(
          urlOrPath,
          headers: placesHeaders,
          fit: fit,
          width: width,
          height: height,
          cacheWidth: targetCacheWidth,
          color: color,
          colorBlendMode: colorBlendMode,
          loadingBuilder: (context, child, loadingProgress) {
            if (loadingProgress == null) return child;
            return placeholder ?? _buildLoadingPlaceholder();
          },
          errorBuilder: (context, error, stackTrace) {
            return errorWidget ?? _buildErrorPlaceholder();
          },
        );
      }

      return CachedNetworkImage(
        imageUrl: urlOrPath,
        httpHeaders: placesHeaders,
        cacheKey: computeCacheKey(urlOrPath),
        fit: fit,
        width: width,
        height: height,
        memCacheWidth: targetCacheWidth,
        color: color,
        colorBlendMode: colorBlendMode,
        placeholder: (_, _) => placeholder ?? _buildLoadingPlaceholder(),
        errorWidget: (_, _, _) => errorWidget ?? _buildErrorPlaceholder(),
      );
    }

    return Image.asset(
      urlOrPath,
      fit: fit,
      width: width,
      height: height,
      cacheWidth: targetCacheWidth,
      color: color,
      colorBlendMode: colorBlendMode,
      errorBuilder: (context, error, stackTrace) {
        return errorWidget ?? _buildErrorPlaceholder();
      },
    );
  }

  Widget _buildLoadingPlaceholder() {
    return Container(
      color: const Color(0xFF262929),
      child: const Center(
        child: SizedBox(
          width: 20,
          height: 20,
          child: CircularProgressIndicator(
            strokeWidth: 2,
            valueColor: AlwaysStoppedAnimation<Color>(Color(0xFF4D5252)),
          ),
        ),
      ),
    );
  }

  Widget _buildErrorPlaceholder() {
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF2A2D2D), Color(0xFF1E2020)],
        ),
      ),
      child: const Center(
        child: Icon(AppIcons.draw, color: Color(0xFF4D5252), size: 26),
      ),
    );
  }
}
