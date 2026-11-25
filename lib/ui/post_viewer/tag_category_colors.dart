import 'package:material_ui/material_ui.dart';

import '../../data/posts/post_detail.dart';

/// Returns the canonical e621 web color for [category] adapted for [brightness]
/// and WCAG 2.1 AA contrast (`>= 4.5:1`).
///
/// Dark mode uses e621's canonical tones with slightly lifted `copyright`
/// (`#E866E8`) and `lore` (`#3CB371`) so labels stay readable on dark/AMOLED
/// surfaces. Light mode darkens pale tones (including `artist` `#946200`) so
/// labels stay crisp on light Material 3 surfaces.
Color tagCategoryColor(PostTagCategory category, Brightness brightness) {
  if (brightness == Brightness.dark) {
    return switch (category) {
      PostTagCategory.artist => const Color(0xFFF2AC08),
      PostTagCategory.contributor => const Color(0xFFC0C0C0),
      PostTagCategory.copyright => const Color(0xFFE866E8),
      PostTagCategory.character => const Color(0xFF00AA00),
      PostTagCategory.species => const Color(0xFFED5D1F),
      PostTagCategory.general => const Color(0xFFB4C7D9),
      PostTagCategory.meta => const Color(0xFFFFFFFF),
      PostTagCategory.lore => const Color(0xFF3CB371),
      PostTagCategory.invalid => const Color(0xFFFF3D3D),
    };
  }

  return switch (category) {
    PostTagCategory.artist => const Color(0xFF946200),
    PostTagCategory.contributor => const Color(0xFF5C6370),
    PostTagCategory.copyright => const Color(0xFFA800A8),
    PostTagCategory.character => const Color(0xFF007A00),
    PostTagCategory.species => const Color(0xFFC7430B),
    PostTagCategory.general => const Color(0xFF2E5A88),
    PostTagCategory.meta => const Color(0xFF3D4450),
    PostTagCategory.lore => const Color(0xFF1B6E1B),
    PostTagCategory.invalid => const Color(0xFFCC1F1F),
  };
}

/// Returns a WCAG AA foreground accent color for an e621 post rating (`s`, `q`,
/// `e`) adapted for [brightness] (suitable for tinted pills & text labels).
Color ratingBadgeColor(String rating, Brightness brightness) {
  final normalized = rating.trim().toLowerCase();
  final code = normalized.isEmpty ? '' : normalized[0];
  if (brightness == Brightness.dark) {
    return switch (code) {
      's' => const Color(0xFF4ADE80),
      'q' => const Color(0xFFFBBF24),
      'e' => const Color(0xFFF87171),
      _ => const Color(0xFF94A3B8),
    };
  }
  return switch (code) {
    's' => const Color(0xFF1B7A2B),
    'q' => const Color(0xFF9A5B00),
    'e' => const Color(0xFFC62828),
    _ => const Color(0xFF475569),
  };
}

/// Returns a WCAG AA solid badge `(background, foreground)` color pair for an
/// e621 post rating (`s`, `q`, `e`) used over image overlays/thumbnails.
({Color background, Color foreground}) ratingSolidBadgeColors(String rating) {
  final normalized = rating.trim().toLowerCase();
  final code = normalized.isEmpty ? '' : normalized[0];
  return switch (code) {
    's' => (background: const Color(0xFF1B7A2B), foreground: Colors.white),
    'q' => (background: const Color(0xFF9A5B00), foreground: Colors.white),
    'e' => (background: const Color(0xFFC62828), foreground: Colors.white),
    _ => (background: const Color(0xFF475569), foreground: Colors.white),
  };
}

/// Returns a WCAG AA crimson heart color for favorited posts adapted for
/// [brightness].
Color favoriteHeartColor(Brightness brightness) {
  return brightness == Brightness.dark
      ? const Color(0xFFFF5252)
      : const Color(0xFFD32F2F);
}

/// Returns the accent color used for the uploader tag chip adapted for
/// [brightness].
Color uploaderTagColor(Brightness brightness) {
  return brightness == Brightness.dark
      ? const Color(0xFF4DA6FF)
      : const Color(0xFF1565C0);
}
