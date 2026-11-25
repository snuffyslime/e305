/// Supported AI image auto-tagging backends.
enum AiTaggerProvider {
  /// Local ONNX booru/e621 tagger downloaded from HuggingFace (e.g. Z3D-E621-Convnext).
  huggingfaceOnnx,

  /// On-device Gemini Nano via Android ML Kit GenAI Prompt API (AICore).
  geminiNano,

  /// On-device Apple Intelligence via FoundationModels (iOS/macOS 27+).
  appleIntelligence,

  /// Cloud Google Gemini API using the user's own API key.
  geminiCloud,

  /// Cloud Anthropic Claude API using the user's own API key.
  claude,

  /// Cloud OpenAI API (or custom OpenAI-compatible endpoint like Ollama/LM Studio).
  openai,
}

/// Preprocessing preset for custom HuggingFace ONNX tagger repositories.
enum HuggingFacePreprocessMode {
  /// Automatically inspect `preprocess.json`, `info.json`, and the ONNX input tensor shape.
  auto,

  /// WD14 / Z3D-E621-Convnext format: NHWC `[1, H, W, 3]`, BGR, pixel range `0..255`, white pad.
  wd14NhwcBgr255,

  /// Standard timm/PyTorch format: NCHW `[1, 3, H, W]`, RGB, pixel range `0..1`, white pad.
  nchwRgb01,

  /// SigLIP / JTP format: NCHW `[1, 3, H, W]`, RGB, pixel range `-1..1`, gray pad.
  nchwRgbNeg1To1,
}

/// Pros, cons, privacy, and NSFW compatibility warnings shown to users before
/// choosing an AI model or provider.
class AiProviderGuidance {
  const AiProviderGuidance({
    required this.title,
    required this.shortLabel,
    required this.nsfwSupportLabel,
    required this.nsfwFriendly,
    required this.privacyLabel,
    required this.costLabel,
    required this.summary,
    required this.pros,
    required this.cons,
  });

  final String title;
  final String shortLabel;
  final String nsfwSupportLabel;
  final bool nsfwFriendly;
  final String privacyLabel;
  final String costLabel;
  final String summary;
  final List<String> pros;
  final List<String> cons;
}

/// Concrete ONNX image preprocessing configuration passed to the native engine.
class OnnxPreprocessConfig {
  const OnnxPreprocessConfig({
    this.inputSize = 448,
    this.layout = 'auto',
    this.colorOrder = 'BGR',
    this.normalization = 'range_0_255',
    this.mean,
    this.std,
    this.padColor = 'white',
    this.applySigmoid = false,
  });

  final int inputSize;

  /// `'auto'`, `'nhwc'`, or `'nchw'`.
  final String layout;

  /// `'BGR'` or `'RGB'`.
  final String colorOrder;

  /// `'range_0_255'`, `'range_0_1'`, `'range_-1_1'`, or `'mean_std'`.
  final String normalization;

  final List<double>? mean;
  final List<double>? std;

  /// `'white'` or `'gray'`.
  final String padColor;

  final bool applySigmoid;
}

/// Curated HuggingFace e621 / booru ONNX tagger model preset.
class HuggingFaceTaggerPreset {
  const HuggingFaceTaggerPreset({
    required this.id,
    required this.name,
    required this.repoId,
    required this.modelFile,
    this.externalDataFile,
    required this.tagsFile,
    this.preprocessFile,
    this.infoFile,
    required this.approximateSizeLabel,
    required this.tagVocabularySummary,
    required this.recommendedThreshold,
    required this.preprocess,
    required this.pros,
    required this.cons,
  });

  final String id;
  final String name;
  final String repoId;
  final String modelFile;
  final String? externalDataFile;
  final String tagsFile;
  final String? preprocessFile;
  final String? infoFile;
  final String approximateSizeLabel;
  final String tagVocabularySummary;
  final double recommendedThreshold;
  final OnnxPreprocessConfig preprocess;
  final List<String> pros;
  final List<String> cons;

  bool get isCustom => id == customPresetId;

  static const String customPresetId = 'custom';
  static const String defaultPresetId = 'z3d_e621_convnext';

  /// Verified public HuggingFace ONNX tagger presets.
  static const List<HuggingFaceTaggerPreset> builtInPresets = [
    HuggingFaceTaggerPreset(
      id: 'z3d_e621_convnext',
      name: 'Z3D-E621-ConvNeXt (Recommended)',
      repoId: 'toynya/Z3D-E621-Convnext',
      modelFile: 'model.onnx',
      tagsFile: 'tags-selected.csv',
      approximateSizeLabel: '~390 MB',
      tagVocabularySummary: 'Trained directly on e621 (~9,500 native tags)',
      recommendedThreshold: 0.35,
      preprocess: OnnxPreprocessConfig(
        inputSize: 448,
        layout: 'nhwc',
        colorOrder: 'BGR',
        normalization: 'range_0_255',
        padColor: 'white',
        applySigmoid: false,
      ),
      pros: [
        'Trained natively on e621 furry artwork and exact e621 tag names.',
        'Best mobile balance: ~390 MB download, fast inference on phone CPUs.',
        'Works 100% offline with both Safe (s) and Explicit (e) posts — never censored.',
      ],
      cons: [
        'Older ConvNeXt model (2023) — may miss newer niche species or 2024–2026 characters.',
        'Does not predict rating tags directly; double-check rating manually.',
      ],
    ),
    HuggingFaceTaggerPreset(
      id: 'eva02_large_e621',
      name: 'EVA02-Large E621 Full v1',
      repoId: 'nzs234/eva02_large_E621_FULL_V1',
      modelFile: 'model.onnx',
      externalDataFile: 'model.onnx.data',
      tagsFile: 'selected_tags.csv',
      preprocessFile: 'preprocess.json',
      approximateSizeLabel: '~1.25 GB',
      tagVocabularySummary:
          '8,783 e621 tags (7,180 general, 1,106 species, 494 character, 3 rating)',
      recommendedThreshold: 0.50,
      preprocess: OnnxPreprocessConfig(
        inputSize: 448,
        layout: 'nchw',
        colorOrder: 'RGB',
        normalization: 'mean_std',
        mean: [0.7058010139741189, 0.6675836722220271, 0.6626594977602157],
        std: [0.3200751353807431, 0.3323665192448117, 0.3356149715782511],
        padColor: 'white',
        applySigmoid: false,
      ),
      pros: [
        'Newer 2026 EVA02-Large architecture with higher accuracy on species, poses, and ratings.',
        'Includes rating predictions (safe/questionable/explicit) alongside 8,783 e621 tags.',
        '100% offline and uncensored on e621 content.',
      ],
      cons: [
        'Large ~1.25 GB download (`model.onnx` + `model.onnx.data`) and higher RAM usage.',
        'Slower per image on mid-range phones than Z3D-E621-ConvNeXt.',
      ],
    ),
    HuggingFaceTaggerPreset(
      id: 'jtp3_hydra_e621',
      name: 'RedRocket JTP-3 ONNX (e621)',
      repoId: '0xk1ru/jtp-3-onnx',
      modelFile: 'model.onnx',
      tagsFile: 'model-labels.csv',
      infoFile: 'info.json',
      approximateSizeLabel: '~2.0 GB',
      tagVocabularySummary: 'RedRocket JTP-3 furry/e621 autotagger',
      recommendedThreshold: 0.55,
      preprocess: OnnxPreprocessConfig(
        inputSize: 224,
        layout: 'auto',
        colorOrder: 'RGB',
        normalization: 'range_-1_1',
        padColor: 'gray',
        applySigmoid: true,
      ),
      pros: [
        'Based on RedRocket’s flagship JTP-3 e621 tagger with very strong furry concept recall.',
        '100% offline and uncensored for Explicit e621 posts.',
      ],
      cons: [
        'Very large (~2.0 GB storage) and heavy RAM requirement — may be slow or out-of-memory on phones with < 8 GB RAM.',
        'No built-in rating output; set post rating yourself.',
      ],
    ),
    HuggingFaceTaggerPreset(
      id: 'wd_swinv2_v3',
      name: 'WD SwinV2 Tagger v3 (General Booru)',
      repoId: 'SmilingWolf/wd-swinv2-tagger-v3',
      modelFile: 'model.onnx',
      tagsFile: 'selected_tags.csv',
      approximateSizeLabel: '~446 MB',
      tagVocabularySummary: 'Danbooru-trained (~10,800 tags, mapped to e621 DB)',
      recommendedThreshold: 0.35,
      preprocess: OnnxPreprocessConfig(
        inputSize: 448,
        layout: 'nhwc',
        colorOrder: 'BGR',
        normalization: 'range_0_255',
        padColor: 'white',
        applySigmoid: false,
      ),
      pros: [
        'Fast, reliable ~446 MB ONNX model with rating predictions.',
        'Works offline & uncensored; great for anime-style characters, outfits, and lighting.',
      ],
      cons: [
        'Trained on Danbooru rather than e621 — weaker on furry anatomy/species tags (aliases are mapped through the local e621 tag database).',
      ],
    ),
  ];

  static HuggingFaceTaggerPreset? byId(String id) {
    for (final preset in builtInPresets) {
      if (preset.id == id) return preset;
    }
    return null;
  }
}

/// Pros, cons, and safety warnings for every [AiTaggerProvider].
AiProviderGuidance guidanceForProvider(AiTaggerProvider provider) {
  return switch (provider) {
    AiTaggerProvider.huggingfaceOnnx => const AiProviderGuidance(
      title: 'Local e621 Tagger (HuggingFace ONNX)',
      shortLabel: 'HuggingFace Local',
      nsfwSupportLabel: 'SFW + NSFW (Uncensored)',
      nsfwFriendly: true,
      privacyLabel: '100% On-device / Private',
      costLabel: 'Free (one-time model download)',
      summary:
          'Runs a dedicated e621/booru ONNX neural network right on your Android device — no API key, no internet after download, and no NSFW censorship.',
      pros: [
        'Trained specifically on e621/booru tags with per-tag confidence scores.',
        'Works on Safe (s), Questionable (q), and Explicit (e) artwork without safety refusals.',
        '100% private and offline after downloading the model from HuggingFace.',
        'Supports curated e621 models plus any custom HuggingFace ONNX repo.',
      ],
      cons: [
        'Requires downloading a 390 MB – 2.0 GB model file onto device storage.',
        'Uses phone CPU and RAM during tagging (large 1–2 GB models need 6–8+ GB RAM).',
        'Currently runs natively via ONNX Runtime on Android (use cloud or custom endpoints on iOS/Desktop).',
      ],
    ),
    AiTaggerProvider.geminiNano => const AiProviderGuidance(
      title: 'Gemini Nano (On-device Android)',
      shortLabel: 'Gemini Nano',
      nsfwSupportLabel: 'SFW / e926 Only (Filtered)',
      nsfwFriendly: false,
      privacyLabel: '100% On-device / Private',
      costLabel: 'Free (built into Android AICore)',
      summary:
          'Uses Google’s on-device Gemini Nano model through Android ML Kit Prompt API. Great for quick SFW descriptions without API keys.',
      pros: [
        'Free, offline, and private — images never leave your phone.',
        'No API key or large manual HuggingFace download required.',
      ],
      cons: [
        'Built-in safety filters CANNOT be disabled — Explicit (e) and many Questionable (q) e621 posts will be refused.',
        'Only supported on select Android devices with AICore (mostly Pixel 9+ and newer flagships).',
        'Smaller general model — invents non-e621 phrases more often than dedicated e621 taggers (filtered through local tag DB).',
      ],
    ),
    AiTaggerProvider.appleIntelligence => const AiProviderGuidance(
      title: 'Apple Intelligence (On-device iOS / macOS)',
      shortLabel: 'Apple Intelligence',
      nsfwSupportLabel: 'SFW / e926 Only (Filtered)',
      nsfwFriendly: false,
      privacyLabel: '100% On-device / Private',
      costLabel: 'Free (built into Apple OS)',
      summary:
          'Uses Apple’s on-device Foundation Models framework with multimodal image attachments on iOS 27 / macOS 27+.',
      pros: [
        'Free, offline, and private on Apple Silicon devices.',
        'No API key needed.',
      ],
      cons: [
        'Apple’s strict built-in safety guardrails CANNOT be disabled — Explicit (e) and suggestive artwork will be blocked.',
        'Multimodal image analysis requires iOS 27 / macOS 27 or later on Apple Intelligence hardware (iPhone 15 Pro+, M-series iPad/Mac).',
        'Not available on Android, Linux, or Windows.',
      ],
    ),
    AiTaggerProvider.geminiCloud => const AiProviderGuidance(
      title: 'Google Gemini (Cloud API Key)',
      shortLabel: 'Gemini API',
      nsfwSupportLabel: 'SFW / Mild Q Only (Filtered)',
      nsfwFriendly: false,
      privacyLabel: 'Cloud (uploads image to Google)',
      costLabel: 'Requires your Gemini API key',
      summary:
          'Uses Google’s cloud Gemini Vision models (e.g. Gemini 2.5 Flash) with your own API key across all platforms.',
      pros: [
        'Works on every device (Android, iOS, Desktop) with zero local storage or RAM impact.',
        'Strong general scene, lighting, clothing, and species understanding.',
      ],
      cons: [
        'Uploads images to Google’s cloud servers and may incur API usage costs.',
        'Safety policies still block sexually explicit e621 artwork even with relaxed thresholds.',
        'Can hallucinate non-canonical tags if your local SQLite tag database is not synced.',
      ],
    ),
    AiTaggerProvider.claude => const AiProviderGuidance(
      title: 'Anthropic Claude (Cloud API Key)',
      shortLabel: 'Claude API',
      nsfwSupportLabel: 'SFW / Mild Q Only (Filtered)',
      nsfwFriendly: false,
      privacyLabel: 'Cloud (uploads image to Anthropic)',
      costLabel: 'Requires your Claude API key',
      summary:
          'Uses Anthropic’s Claude Vision models (e.g. Claude Sonnet / Haiku) with your own API key across all platforms.',
      pros: [
        'Works on every device with very strong visual reasoning, art style, and pose recognition.',
        'No local model download or heavy device RAM needed.',
      ],
      cons: [
        'Uploads images to Anthropic’s servers and bills per API token.',
        'Refuses sexually explicit (e) e621 artwork due to Anthropic usage policies.',
        'Best paired with a synced local e621 tag database to validate tag names.',
      ],
    ),
    AiTaggerProvider.openai => const AiProviderGuidance(
      title: 'OpenAI / Compatible Vision API',
      shortLabel: 'OpenAI / Custom',
      nsfwSupportLabel: 'Filtered on OpenAI (Uncensored on Local Server)',
      nsfwFriendly: false,
      privacyLabel: 'Cloud (or Local via custom Base URL)',
      costLabel: 'API key (or free with local Ollama / LM Studio)',
      summary:
          'Calls OpenAI Vision models (e.g. GPT-4o mini) or any OpenAI-compatible endpoint such as a local Ollama / LM Studio / vLLM server.',
      pros: [
        'Works on all platforms with strong vision quality.',
        'Custom Base URL lets you point to a self-hosted / local uncensored VLM (Ollama, LM Studio, OpenRouter).',
      ],
      cons: [
        'Official OpenAI API uploads images to OpenAI, charges per token, and blocks sexually explicit e621 artwork.',
        'Self-hosted endpoints require running your own server on PC/LAN.',
      ],
    ),
  };
}

/// Image input accepted by [AiTaggerService].
class AiImageInput {
  const AiImageInput({this.localPath, this.remoteUrl})
    : assert(localPath != null || remoteUrl != null);

  final String? localPath;
  final String? remoteUrl;
}

/// A single AI-suggested tag, enriched against the local SQLite tag database.
class AiTagSuggestion {
  const AiTagSuggestion({
    required this.tag,
    required this.matchedInDatabase,
    this.category = 0,
    this.postCount,
    this.confidence,
    this.resolvedFromAlias,
    this.alreadyPresent = false,
  });

  /// Canonical tag name (resolved through `tag_aliases` when DB is available).
  final String tag;

  /// Whether this tag matched a real entry or active alias in `TagDatabase`.
  final bool matchedInDatabase;

  /// e621 tag category (`0` general, `1` artist, `3` copyright, `4` character,
  /// `5` species, `7` meta, `8` lore).
  final int category;

  /// Number of posts on e621 using this tag (when matched in local DB).
  final int? postCount;

  /// Optional model probability/confidence (`0.0..1.0`, from ONNX taggers).
  final double? confidence;

  /// Original alias name if the local DB mapped it to [tag] (e.g. `k9` → `canine`).
  final String? resolvedFromAlias;

  /// `true` when the post already has this tag in its current tag list.
  final bool alreadyPresent;
}

/// Full output returned by an AI auto-tagging run.
class AiTaggingResult {
  const AiTaggingResult({
    required this.provider,
    required this.modelLabel,
    required this.suggestions,
    required this.databaseChecked,
    this.suggestedRating,
    this.filteredOutCount = 0,
    this.warnings = const [],
  });

  final AiTaggerProvider provider;
  final String modelLabel;
  final List<AiTagSuggestion> suggestions;
  final bool databaseChecked;

  /// Optional predicted rating (`'s'`, `'q'`, or `'e'`).
  final String? suggestedRating;

  /// Number of AI-proposed tags dropped because they were not in the local DB.
  final int filteredOutCount;

  /// Non-fatal warnings (e.g. local tag DB not synced yet).
  final List<String> warnings;
}

/// Typed exception surfaced cleanly to UI when AI tagging fails or is blocked.
class AiTaggerException implements Exception {
  const AiTaggerException(
    this.message, {
    this.code = 'AI_TAGGER_ERROR',
    this.isSafetyBlock = false,
    this.needsConfiguration = false,
  });

  final String message;
  final String code;
  final bool isSafetyBlock;
  final bool needsConfiguration;

  @override
  String toString() => 'AiTaggerException($code): $message';
}
