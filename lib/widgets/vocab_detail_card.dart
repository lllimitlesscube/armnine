import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../models/scanned_word.dart';
import '../theme/app_theme.dart';

enum VocabCardVariant {
  darkOverlay,
  editorialLight,
}

/// Formal dictionary entry card with two purposeful surfaces:
/// [VocabCardVariant.darkOverlay] for the camera viewfinder (matte dark chrome,
/// zero blur) and [VocabCardVariant.editorialLight] for reading/captured pages.
class VocabDetailCard extends StatelessWidget {
  const VocabDetailCard({
    super.key,
    required this.entry,
    required this.isLoading,
    required this.isSaved,
    required this.onSpeak,
    required this.onToggleSave,
    this.onClose,
    this.compact = false,
    this.variant = VocabCardVariant.darkOverlay,
  });

  final VocabEntry? entry;
  final bool isLoading;
  final bool isSaved;
  final VoidCallback onSpeak;
  final VoidCallback onToggleSave;
  final VoidCallback? onClose;
  final bool compact;
  final VocabCardVariant variant;

  bool get _isDark => variant == VocabCardVariant.darkOverlay;

  @override
  Widget build(BuildContext context) {
    final bgColor = _isDark ? AppTheme.opticalChrome : AppTheme.paperSurface;
    final borderColor = _isDark ? AppTheme.opticalBorder : AppTheme.paperBorder;

    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: 16,
        vertical: (entry == null && !isLoading) ? 12 : (compact ? 12 : 16),
      ),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: borderColor, width: 1),
        boxShadow: _isDark
            ? [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.35),
                  blurRadius: 16,
                  offset: const Offset(0, 6),
                ),
              ]
            : null,
      ),
      child: _buildBody(),
    );
  }

  Widget _buildBody() {
    final inkPrimary =
        _isDark ? AppTheme.opticalInkPrimary : AppTheme.inkPrimary;
    final inkMuted =
        _isDark ? AppTheme.opticalInkSecondary : AppTheme.inkSecondary;
    final accentGold = _isDark ? AppTheme.goldDark : AppTheme.goldLight;
    final meaningSurface = _isDark
        ? Colors.white.withValues(alpha: 0.06)
        : AppTheme.paperBackground;
    final dividerColor = _isDark
        ? Colors.white.withValues(alpha: 0.12)
        : AppTheme.paperBorder;

    if (entry == null && !isLoading) {
      return Row(
        children: [
          Icon(
            CupertinoIcons.viewfinder,
            color: accentGold,
            size: 18,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              'เล็งกรอบไปที่คำศัพท์ภาษาอังกฤษเพื่อแปลทันที',
              style: TextStyle(
                color: inkMuted,
                fontSize: 13.5,
                fontWeight: FontWeight.w500,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      );
    }

    final current = entry;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(
              child: Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                runSpacing: 2,
                children: [
                  Text(
                    current?.word ?? 'กำลังค้นหา...',
                    style: TextStyle(
                      color: inkPrimary,
                      fontSize: compact ? 19 : 21,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.3,
                    ),
                  ),
                  if (current?.partOfSpeech != null &&
                      current!.partOfSpeech!.isNotEmpty)
                    Text(
                      current.partOfSpeech!,
                      style: TextStyle(
                        color: inkMuted,
                        fontSize: 12.5,
                        fontStyle: FontStyle.italic,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  if (current?.phonetic != null &&
                      current!.phonetic!.isNotEmpty)
                    Text(
                      current.phonetic!,
                      style: TextStyle(
                        color: inkMuted,
                        fontSize: 12.5,
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            _ActionIconButton(
              icon: CupertinoIcons.speaker_2,
              tooltip: 'ฟังเสียงอ่าน',
              color: inkPrimary,
              isDark: _isDark,
              onTap: onSpeak,
            ),
            const SizedBox(width: 6),
            _ActionIconButton(
              icon: isSaved
                  ? CupertinoIcons.bookmark_fill
                  : CupertinoIcons.bookmark,
              tooltip: isSaved ? 'บันทึกแล้ว' : 'บันทึกคำศัพท์',
              color: isSaved ? accentGold : inkPrimary,
              isDark: _isDark,
              onTap: onToggleSave,
            ),
            if (onClose != null) ...[
              const SizedBox(width: 6),
              _ActionIconButton(
                icon: CupertinoIcons.xmark,
                tooltip: 'ปิด',
                color: inkMuted,
                isDark: _isDark,
                onTap: onClose!,
              ),
            ],
          ],
        ),
        const SizedBox(height: 10),
        if (isLoading && current == null)
          Row(
            children: [
              SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(
                  strokeWidth: 1.8,
                  color: accentGold,
                ),
              ),
              const SizedBox(width: 8),
              Text(
                'กำลังแปลคำศัพท์...',
                style: TextStyle(color: inkMuted, fontSize: 13.5),
              ),
            ],
          )
        else if (current != null) ...[
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            decoration: BoxDecoration(
              color: meaningSurface,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: dividerColor, width: 0.75),
            ),
            child: Text(
              current.thaiMeaning,
              style: TextStyle(
                color: _isDark ? AppTheme.goldDark : AppTheme.oxfordNavy,
                fontSize: compact ? 16 : 17.5,
                fontWeight: FontWeight.w600,
                height: 1.35,
              ),
            ),
          ),
          if (!compact &&
              current.englishDefinition != null &&
              current.englishDefinition!.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              current.englishDefinition!,
              style: TextStyle(
                color: inkPrimary,
                fontSize: 13,
                height: 1.4,
              ),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ],
          if (!compact &&
              current.exampleSentence != null &&
              current.exampleSentence!.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              '“${current.exampleSentence!}”',
              style: TextStyle(
                color: inkMuted,
                fontSize: 12.5,
                fontStyle: FontStyle.italic,
                height: 1.35,
              ),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ],
          const SizedBox(height: 8),
          Row(
            children: [
              Text(
                current.source,
                style: TextStyle(
                  color: inkMuted,
                  fontSize: 11,
                  fontWeight: FontWeight.w500,
                  letterSpacing: 0.2,
                ),
              ),
              if (isLoading) ...[
                const SizedBox(width: 8),
                SizedBox(
                  width: 10,
                  height: 10,
                  child: CircularProgressIndicator(
                    strokeWidth: 1.5,
                    color: accentGold,
                  ),
                ),
              ],
            ],
          ),
        ],
      ],
    );
  }
}

class _ActionIconButton extends StatelessWidget {
  const _ActionIconButton({
    required this.icon,
    required this.tooltip,
    required this.color,
    required this.isDark,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final Color color;
  final bool isDark;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: isDark
            ? Colors.white.withValues(alpha: 0.08)
            : AppTheme.paperBackground,
        shape: CircleBorder(
          side: BorderSide(
            color: isDark ? AppTheme.opticalBorder : AppTheme.paperBorder,
            width: 0.75,
          ),
        ),
        child: InkWell(
          onTap: onTap,
          customBorder: const CircleBorder(),
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: Icon(icon, color: color, size: 17),
          ),
        ),
      ),
    );
  }
}
