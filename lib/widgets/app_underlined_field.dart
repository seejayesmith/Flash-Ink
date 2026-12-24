import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import '../theme/app_theme.dart';
import 'package:flash_ink/theme/app_icons.dart';

const Set<String> _hintStopWords = {
  'a',
  'account',
  'an',
  'and',
  'eg',
  'enter',
  'for',
  'input',
  'my',
  'of',
  'optional',
  'or',
  'please',
  'required',
  'the',
  'to',
  'type',
  'your',
};

const Map<String, String> _hintSynonyms = {
  'cell': 'phone',
  'mail': 'email',
  'mobile': 'phone',
  'otp': 'code',
  'passcode': 'password',
  'pwd': 'password',
};

Set<String> _normalizeFieldTokens(String value) {
  final cleaned = value
      .toLowerCase()
      .replaceAll(RegExp(r'\be\.g\.?\b'), ' ')
      .replaceAll(RegExp(r'[^a-z0-9\s]'), ' ');
  final tokens = <String>{};
  for (final raw in cleaned.split(RegExp(r'\s+'))) {
    if (raw.isEmpty) continue;
    final canonical = _hintSynonyms[raw] ?? raw;
    if (_hintStopWords.contains(canonical)) continue;
    tokens.add(canonical);
  }
  return tokens;
}

/// Returns `true` when [hintText] merely repeats or closely mirrors [label]
/// instead of showing a concrete format example or helpful prompt.
bool isRedundantInputHint({
  required String? label,
  required String? hintText,
}) {
  if (label == null || hintText == null) return false;
  if (label.trim().isEmpty || hintText.trim().isEmpty) return false;

  final labelTokens = _normalizeFieldTokens(label);
  final hintTokens = _normalizeFieldTokens(hintText);
  if (labelTokens.isEmpty || hintTokens.isEmpty) return false;

  if (labelTokens.length == hintTokens.length &&
      labelTokens.containsAll(hintTokens)) {
    return true;
  }

  if (labelTokens.length >= 2 && hintTokens.containsAll(labelTokens)) {
    return true;
  }

  if (hintTokens.length >= 2 && labelTokens.containsAll(hintTokens)) {
    return true;
  }

  return false;
}

/// External field label positioned above an underlined input.
class AppFieldLabel extends StatelessWidget {
  const AppFieldLabel(
    this.text, {
    super.key,
    this.color = AppTheme.inputLabel,
    this.bottomSpacing = 6.0,
  });

  final String text;
  final Color color;
  final double bottomSpacing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(bottom: bottomSpacing),
      child: Text(
        text,
        style: GoogleFonts.plusJakartaSans(
          color: color,
          fontSize: 14.0,
          fontWeight: FontWeight.w500,
        ),
      ),
    );
  }
}

/// Shared minimalist dark underlined [InputDecoration] builders.
class AppInputDecoration {
  const AppInputDecoration._();

  /// Returns an underlined [InputDecoration] with transparent background,
  /// thin bottom border, and neutral white focus state (no gold accents).
  static InputDecoration underlined({
    String? hintText,
    Widget? prefixIcon,
    BoxConstraints? prefixIconConstraints,
    Widget? suffixIcon,
    BoxConstraints? suffixIconConstraints,
    String? prefixText,
    TextStyle? prefixStyle,
    String? suffixText,
    TextStyle? suffixStyle,
    String? errorText,
    String? helperText,
    String? counterText,
    bool isDense = false,
    EdgeInsetsGeometry? contentPadding,
  }) {
    return InputDecoration(
      filled: false,
      fillColor: Colors.transparent,
      isDense: isDense,
      contentPadding:
          contentPadding ?? const EdgeInsets.symmetric(vertical: 12.0),
      hintText: hintText,
      hintStyle: GoogleFonts.plusJakartaSans(
        color: AppTheme.inputHint,
        fontSize: 15.0,
        fontWeight: FontWeight.w400,
      ),
      errorText: errorText,
      errorStyle: GoogleFonts.plusJakartaSans(
        color: AppTheme.inputError,
        fontSize: 12.0,
        fontWeight: FontWeight.w500,
      ),
      helperText: helperText,
      helperStyle: GoogleFonts.plusJakartaSans(
        color: AppTheme.navInactive,
        fontSize: 12.0,
      ),
      counterText: counterText,
      prefixText: prefixText,
      prefixStyle: prefixStyle ??
          GoogleFonts.plusJakartaSans(
            color: AppTheme.navInactive,
            fontSize: 15.0,
          ),
      suffixText: suffixText,
      suffixStyle: suffixStyle ??
          GoogleFonts.plusJakartaSans(
            color: AppTheme.navInactive,
            fontSize: 15.0,
          ),
      prefixIcon: prefixIcon,
      prefixIconConstraints: prefixIconConstraints,
      suffixIcon: suffixIcon,
      suffixIconConstraints: suffixIconConstraints,
      prefixIconColor: AppTheme.inputIconColor,
      suffixIconColor: AppTheme.inputIconColor,
      border: const UnderlineInputBorder(
        borderSide: BorderSide(color: AppTheme.darkBorder, width: 1.0),
      ),
      enabledBorder: const UnderlineInputBorder(
        borderSide: BorderSide(color: AppTheme.darkBorder, width: 1.0),
      ),
      focusedBorder: const UnderlineInputBorder(
        borderSide: BorderSide(color: AppTheme.textPrimary, width: 1.5),
      ),
      errorBorder: const UnderlineInputBorder(
        borderSide: BorderSide(color: AppTheme.inputError, width: 1.0),
      ),
      focusedErrorBorder: const UnderlineInputBorder(
        borderSide: BorderSide(color: AppTheme.inputError, width: 1.5),
      ),
      disabledBorder: const UnderlineInputBorder(
        borderSide: BorderSide(color: AppTheme.inputDisabledBorder, width: 1.0),
      ),
    );
  }
}

/// Minimalist dark underlined [TextFormField] with an external label above the
/// field and built-in password visibility toggle support.
class AppUnderlinedTextField extends StatefulWidget {
  const AppUnderlinedTextField({
    super.key,
    this.label,
    this.labelBottomSpacing = 6.0,
    this.hintText,
    this.prefixIcon,
    this.prefixIconWidget,
    this.suffixIcon,
    this.isPassword = false,
    this.controller,
    this.initialValue,
    this.focusNode,
    this.validator,
    this.autovalidateMode,
    this.keyboardType,
    this.textInputAction,
    this.textCapitalization = TextCapitalization.none,
    this.inputFormatters,
    this.onChanged,
    this.onFieldSubmitted,
    this.onTap,
    this.onEditingComplete,
    this.onSaved,
    this.enabled = true,
    this.readOnly = false,
    this.autofocus = false,
    this.autocorrect = true,
    this.enableSuggestions = true,
    this.maxLines = 1,
    this.minLines,
    this.maxLength,
    this.autofillHints,
    this.style,
    this.errorText,
    this.helperText,
    this.counterText,
    this.prefixText,
    this.suffixText,
    this.contentPadding,
  });

  final String? label;
  final double labelBottomSpacing;
  final String? hintText;
  final IconData? prefixIcon;
  final Widget? prefixIconWidget;
  final Widget? suffixIcon;
  final bool isPassword;
  final TextEditingController? controller;
  final String? initialValue;
  final FocusNode? focusNode;
  final FormFieldValidator<String>? validator;
  final AutovalidateMode? autovalidateMode;
  final TextInputType? keyboardType;
  final TextInputAction? textInputAction;
  final TextCapitalization textCapitalization;
  final List<TextInputFormatter>? inputFormatters;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onFieldSubmitted;
  final GestureTapCallback? onTap;
  final VoidCallback? onEditingComplete;
  final FormFieldSetter<String>? onSaved;
  final bool enabled;
  final bool readOnly;
  final bool autofocus;
  final bool autocorrect;
  final bool enableSuggestions;
  final int? maxLines;
  final int? minLines;
  final int? maxLength;
  final Iterable<String>? autofillHints;
  final TextStyle? style;
  final String? errorText;
  final String? helperText;
  final String? counterText;
  final String? prefixText;
  final String? suffixText;
  final EdgeInsetsGeometry? contentPadding;

  @override
  State<AppUnderlinedTextField> createState() => _AppUnderlinedTextFieldState();
}

class _AppUnderlinedTextFieldState extends State<AppUnderlinedTextField> {
  bool _obscureText = true;

  Widget? _buildPrefixIcon() {
    if (widget.prefixIconWidget != null) {
      return widget.prefixIconWidget;
    }
    if (widget.prefixIcon != null) {
      return Padding(
        padding: const EdgeInsets.only(right: 12.0),
        child: Icon(widget.prefixIcon, size: 20.0),
      );
    }
    return null;
  }

  Widget? _buildSuffixIcon() {
    if (widget.isPassword) {
      return IconButton(
        onPressed: widget.enabled
            ? () => setState(() => _obscureText = !_obscureText)
            : null,
        icon: Icon(
          _obscureText
              ? AppIcons.visibility
              : AppIcons.visibilityOff,
          size: 20.0,
        ),
        padding: EdgeInsets.zero,
        constraints: const BoxConstraints(minWidth: 32.0, minHeight: 24.0),
        splashRadius: 18.0,
        tooltip: _obscureText ? 'Show password' : 'Hide password',
      );
    }
    return widget.suffixIcon;
  }

  @override
  Widget build(BuildContext context) {
    assert(
      !isRedundantInputHint(label: widget.label, hintText: widget.hintText),
      'AppUnderlinedTextField hintText ("${widget.hintText}") duplicates its '
      'label ("${widget.label}"). Use a concrete format example (e.g. '
      '"you@example.com") or omit hintText.',
    );

    final effectivePrefix = _buildPrefixIcon();
    final effectiveSuffix = _buildSuffixIcon();

    final field = TextFormField(
      controller: widget.controller,
      initialValue: widget.initialValue,
      focusNode: widget.focusNode,
      validator: widget.validator,
      autovalidateMode: widget.autovalidateMode,
      keyboardType: widget.keyboardType,
      textInputAction: widget.textInputAction,
      textCapitalization: widget.textCapitalization,
      inputFormatters: widget.inputFormatters,
      onChanged: widget.onChanged,
      onFieldSubmitted: widget.onFieldSubmitted,
      onTap: widget.onTap,
      onEditingComplete: widget.onEditingComplete,
      onSaved: widget.onSaved,
      enabled: widget.enabled,
      readOnly: widget.readOnly,
      autofocus: widget.autofocus,
      autocorrect: widget.isPassword ? false : widget.autocorrect,
      enableSuggestions: widget.isPassword ? false : widget.enableSuggestions,
      obscureText: widget.isPassword ? _obscureText : false,
      maxLines: widget.isPassword ? 1 : widget.maxLines,
      minLines: widget.isPassword ? null : widget.minLines,
      maxLength: widget.maxLength,
      autofillHints: widget.autofillHints,
      cursorColor: AppTheme.textPrimary,
      style: widget.style ??
          GoogleFonts.plusJakartaSans(
            color: widget.enabled ? AppTheme.textPrimary : AppTheme.navInactive,
            fontSize: 15.0,
            fontWeight: FontWeight.w400,
          ),
      decoration: AppInputDecoration.underlined(
        hintText: widget.hintText,
        prefixIcon: effectivePrefix,
        prefixIconConstraints: widget.prefixIcon != null
            ? const BoxConstraints(minWidth: 32.0, minHeight: 24.0)
            : null,
        suffixIcon: effectiveSuffix,
        suffixIconConstraints: widget.isPassword
            ? const BoxConstraints(minWidth: 32.0, minHeight: 24.0)
            : null,
        errorText: widget.errorText,
        helperText: widget.helperText,
        counterText: widget.counterText,
        prefixText: widget.prefixText,
        suffixText: widget.suffixText,
        contentPadding: widget.contentPadding,
      ),
    );

    if (widget.label == null || widget.label!.isEmpty) {
      return field;
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        AppFieldLabel(
          widget.label!,
          bottomSpacing: widget.labelBottomSpacing,
        ),
        field,
      ],
    );
  }
}
