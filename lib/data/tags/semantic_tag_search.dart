import 'dart:collection';
import 'dart:math' as math;

import 'package:dio/dio.dart';

import '../accounts/site_account.dart';
import '../api/e621_api_client.dart';
import '../posts/post_summary.dart';
import 'tag_database_repository.dart';

/// A single tag candidate discovered by semantic plain-English search.
class SemanticTagMatch {
  const SemanticTagMatch({
    required this.tag,
    required this.score,
    required this.matchReason,
    this.description,
    this.isWikiMatch = false,
  });

  /// Canonical e621 tag suggestion (name, category, postCount, optional alias).
  final TagSuggestion tag;

  /// Relevance score used to sort matches highest-first.
  final double score;

  /// Human-readable explanation of why this tag matched (e.g. `Matches "woods"`).
  final String matchReason;

  /// Optional plain-English excerpt from the tag's e621 wiki page.
  final String? description;

  /// Whether this match came from e621's wiki definition search.
  final bool isWikiMatch;

  SemanticTagMatch copyWith({
    TagSuggestion? tag,
    double? score,
    String? matchReason,
    String? description,
    bool? isWikiMatch,
  }) {
    return SemanticTagMatch(
      tag: tag ?? this.tag,
      score: score ?? this.score,
      matchReason: matchReason ?? this.matchReason,
      description: description ?? this.description,
      isWikiMatch: isWikiMatch ?? this.isWikiMatch,
    );
  }
}

/// Output of translating a plain-English search bar sentence into executable
/// e621 search tags plus interactive related suggestions.
class SemanticQueryTranslation {
  const SemanticQueryTranslation({
    required this.tags,
    required this.suggestions,
  });

  /// Canonical e621 search tokens (translated tags + preserved metatags /
  /// explicit `-exclusions`).
  final List<String> tags;

  /// Additional ranked semantic suggestions not already in [tags].
  final List<SemanticTagMatch> suggestions;

  /// Ready-to-submit space-separated e621 tag query.
  String get compiledQuery => tags.join(' ');
}

/// Curated plain-English concept & beginner-slang dictionary mapping everyday
/// descriptions to canonical e621 tags.
///
/// Works instantaneously offline (<1 ms) and is cross-referenced against the
/// local SQLite [TagDatabaseRepository] whenever synced so returned tags always
/// carry canonical e621 names, categories, and post counts.
class SemanticTagDictionary {
  const SemanticTagDictionary._();

  static const Set<String> _stopWords = {
    'a',
    'an',
    'the',
    'and',
    'or',
    'of',
    'in',
    'on',
    'at',
    'to',
    'for',
    'with',
    'by',
    'from',
    'into',
    'is',
    'are',
    'was',
    'be',
    'being',
    'has',
    'have',
    'having',
    'who',
    'that',
    'this',
    'their',
    'his',
    'her',
    'its',
    'wearing',
    'wear',
    'character',
    'characters',
    'person',
    'someone',
    'something',
    'thing',
    'picture',
    'image',
    'pic',
    'art',
    'artwork',
    'very',
    'really',
    'some',
    'just',
    'like',
    'looks',
    'looking',
  };

  /// Multi-word plain-English phrases checked BEFORE stop-word stripping.
  static const Map<String, List<String>> phraseMap = {
    // Character types & species phrases
    'dog person': ['anthro', 'canine', 'dog'],
    'cat person': ['anthro', 'feline', 'cat'],
    'fox person': ['anthro', 'fox'],
    'wolf person': ['anthro', 'wolf'],
    'animal person': ['anthro'],
    'on four legs': ['feral', 'quadruped'],
    'four legs': ['feral', 'quadruped'],
    'red panda': ['red_panda', 'ailurid'],
    'polar bear': ['polar_bear', 'bear'],
    'snow leopard': ['snow_leopard', 'big_cat'],
    'big cat': ['pantherine', 'felid', 'feline'],
    'sea creature': ['marine', 'aquatic'],
    'mythical creature': ['mythological_creature'],
    'slime girl': ['goo_creature', 'female'],
    'slime boy': ['goo_creature', 'male'],
    // Camera, framing & gaze
    'looking at camera': ['looking_at_viewer', 'eye_contact'],
    'at camera': ['looking_at_viewer', 'eye_contact'],
    'facing camera': ['looking_at_viewer', 'front_view'],
    'eye contact': ['looking_at_viewer', 'eye_contact'],
    'looking back': ['looking_back', 'looking_over_shoulder'],
    'over shoulder': ['looking_over_shoulder', 'looking_back'],
    'from behind': ['from_behind', 'rear_view'],
    'from above': ['high-angle_view', 'bird\'s-eye_view'],
    'from below': ['low-angle_view', 'worm\'s-eye_view'],
    'close up': ['close-up', 'portrait'],
    'full body': ['full-length_portrait'],
    'upper body': ['half-length_portrait', 'bust_portrait'],
    'side view': ['side_view', 'profile'],
    // Poses & actions
    'on bed': ['on_bed', 'bed', 'lying'],
    'in bed': ['on_bed', 'bed', 'lying'],
    'on couch': ['on_couch', 'couch', 'sitting'],
    'on sofa': ['on_couch', 'couch', 'sitting'],
    'on floor': ['on_floor', 'floor'],
    'on ground': ['on_ground', 'outside'],
    'lying down': ['lying', 'on_back', 'on_side'],
    'laying down': ['lying', 'on_back', 'on_side'],
    'holding hands': ['holding_hands', 'duo'],
    'peace sign': ['v_sign', 'hand_gesture'],
    'thumbs up': ['thumbs_up', 'hand_gesture'],
    'arms crossed': ['crossed_arms'],
    'hands on hips': ['hands_on_hips'],
    'tongue out': ['tongue_out', 'tongue'],
    'open mouth': ['open_mouth'],
    'closed eyes': ['eyes_closed'],
    'eyes closed': ['eyes_closed'],
    'two characters': ['duo'],
    'three characters': ['trio'],
    'multiple characters': ['group'],
    'no characters': ['zero_pictured'],
    // Clothing & accessories
    'thigh highs': ['thigh_highs', 'stockings'],
    'knee socks': ['knee_highs', 'socks'],
    'crop top': ['crop_top', 'midriff'],
    'tank top': ['tank_top', 'sleeveless'],
    'swim suit': ['swimwear', 'swimsuit'],
    'bathing suit': ['swimwear', 'swimsuit'],
    't shirt': ['t-shirt', 'shirt'],
    'fingerless gloves': ['fingerless_gloves', 'gloves'],
    'bow tie': ['bowtie'],
    'leather jacket': ['leather_jacket', 'jacket'],
    'no clothes': ['nude'],
    'without clothes': ['nude'],
    // Backgrounds & lighting
    'simple background': ['simple_background', 'white_background'],
    'plain background': ['simple_background', 'white_background'],
    'white background': ['white_background', 'simple_background'],
    'black background': ['black_background', 'dark_background'],
    'dark background': ['dark_background', 'black_background'],
    'transparent background': ['transparent_background'],
    'night sky': ['night_sky', 'night', 'stars'],
    'outer space': ['outer_space', 'space', 'stars'],
    'in the woods': ['forest', 'tree', 'outside'],
    'in woods': ['forest', 'tree', 'outside'],
    'at night': ['night', 'dark'],
    'at beach': ['beach', 'ocean', 'outside'],
    'on beach': ['beach', 'ocean', 'outside'],
    'under water': ['underwater', 'water'],
    'hot spring': ['hot_spring', 'steam', 'water'],
    // Art styles & meta
    'pixel art': ['pixel_(artwork)'],
    '3d render': ['3d_(artwork)'],
    '3d model': ['3d_(artwork)'],
    'line art': ['line_art', 'monochrome'],
    'speech bubble': ['speech_bubble', 'dialogue', 'comic'],
    'word bubble': ['speech_bubble', 'dialogue', 'comic'],
    'character sheet': ['reference_sheet', 'model_sheet'],
    'ref sheet': ['reference_sheet', 'model_sheet'],
    'reference sheet': ['reference_sheet'],
    'high res': ['hi_res', 'absurd_res'],
    'high resolution': ['hi_res', 'absurd_res'],
    'black and white': ['monochrome', 'greyscale'],
    'comic page': ['comic', 'multi_panel'],
    'anime style': ['anime_style'],
    'water color': ['watercolor_(artwork)', 'traditional_media_(artwork)'],
    'oil painting': ['painting_(artwork)', 'traditional_media_(artwork)'],
    'digital painting': ['digital_painting_(artwork)'],
    'glowing eyes': ['glowing_eyes', 'glowing'],
    'big muscles': ['muscular', 'big_muscles'],
    'big tail': ['big_tail', 'thick_tail', 'fluffy_tail'],
    'fluffy tail': ['fluffy_tail', 'big_tail', 'tail'],
    'long hair': ['long_hair', 'hair'],
    'short hair': ['short_hair', 'hair'],
    'messy hair': ['messy_hair', 'hair'],
    'curly hair': ['curly_hair', 'hair'],
    'paw pads': ['pawpads', 'paws'],
    'toe beans': ['pawpads', 'paws'],
  };

  /// Single-word plain-English concept → canonical e621 tags.
  static const Map<String, List<String>> wordMap = {
    // Character types & species
    'furry': ['anthro', 'fur'],
    'furries': ['anthro', 'fur'],
    'anthropomorphic': ['anthro'],
    'feral': ['feral', 'quadruped'],
    'quadruped': ['feral', 'quadruped'],
    'human': ['human', 'humanoid'],
    'dog': ['canine', 'dog', 'domestic_dog'],
    'doggy': ['canine', 'dog', 'domestic_dog'],
    'puppy': ['canine', 'dog', 'young'],
    'hound': ['canine', 'dog'],
    'wolf': ['wolf', 'canine', 'canid'],
    'fox': ['fox', 'canid', 'vulpine'],
    'coyote': ['coyote', 'canid'],
    'jackal': ['jackal', 'canid'],
    'cat': ['feline', 'cat', 'domestic_cat'],
    'kitty': ['feline', 'cat', 'domestic_cat'],
    'kitten': ['feline', 'cat', 'young'],
    'lion': ['lion', 'pantherine', 'feline'],
    'tiger': ['tiger', 'pantherine', 'feline'],
    'leopard': ['leopard', 'pantherine', 'feline'],
    'cheetah': ['cheetah', 'feline'],
    'panther': ['panther', 'pantherine', 'feline'],
    'bunny': ['rabbit', 'lagomorph'],
    'rabbit': ['rabbit', 'lagomorph'],
    'hare': ['hare', 'lagomorph'],
    'dragon': ['dragon', 'scalie'],
    'wyvern': ['wyvern', 'dragon', 'scalie'],
    'kobold': ['kobold', 'scalie'],
    'lizard': ['lizard', 'reptile', 'scalie'],
    'reptile': ['reptile', 'scalie'],
    'snake': ['snake', 'reptile', 'scalie'],
    'dino': ['dinosaur', 'scalie'],
    'dinosaur': ['dinosaur', 'scalie'],
    'crocodile': ['crocodilian', 'reptile', 'scalie'],
    'alligator': ['alligator', 'crocodilian', 'scalie'],
    'turtle': ['turtle', 'reptile', 'scalie'],
    'bird': ['avian', 'bird'],
    'owl': ['owl', 'avian', 'bird'],
    'hawk': ['hawk', 'avian', 'bird'],
    'eagle': ['eagle', 'avian', 'bird'],
    'crow': ['crow', 'corvid', 'avian'],
    'raven': ['raven', 'corvid', 'avian'],
    'duck': ['duck', 'avian', 'bird'],
    'griffin': ['gryphon', 'avian'],
    'gryphon': ['gryphon', 'avian'],
    'horse': ['horse', 'equid', 'equine'],
    'pony': ['pony', 'equid', 'equine'],
    'unicorn': ['unicorn', 'equid'],
    'donkey': ['donkey', 'equid'],
    'deer': ['deer', 'cervid'],
    'elk': ['elk', 'cervid'],
    'moose': ['moose', 'cervid'],
    'cow': ['bovine', 'bovid', 'cow'],
    'bull': ['bull', 'bovine', 'bovid'],
    'goat': ['goat', 'caprine', 'bovid'],
    'sheep': ['sheep', 'bovid'],
    'ram': ['ram', 'sheep', 'bovid'],
    'pig': ['pig', 'porcine'],
    'boar': ['boar', 'porcine'],
    'bear': ['bear', 'ursid'],
    'panda': ['panda', 'bear', 'ursid'],
    'shark': ['shark', 'marine'],
    'orca': ['orca', 'cetacean', 'marine'],
    'whale': ['whale', 'cetacean', 'marine'],
    'dolphin': ['dolphin', 'cetacean', 'marine'],
    'fish': ['fish', 'marine'],
    'octopus': ['octopus', 'cephalopod', 'marine'],
    'squid': ['squid', 'cephalopod', 'marine'],
    'mouse': ['mouse', 'rodent'],
    'rat': ['rat', 'rodent'],
    'squirrel': ['squirrel', 'rodent'],
    'hamster': ['hamster', 'rodent'],
    'beaver': ['beaver', 'rodent'],
    'bat': ['bat', 'chiropteran'],
    'raccoon': ['raccoon', 'procyonid'],
    'otter': ['otter', 'mustelid'],
    'ferret': ['ferret', 'mustelid'],
    'weasel': ['weasel', 'mustelid'],
    'badger': ['badger', 'mustelid'],
    'skunk': ['skunk', 'mephitid'],
    'hyena': ['hyena', 'hyaenid'],
    'kangaroo': ['kangaroo', 'marsupial'],
    'opossum': ['opossum', 'marsupial'],
    'possum': ['opossum', 'marsupial'],
    'monkey': ['monkey', 'primate'],
    'ape': ['ape', 'primate'],
    'bug': ['insect', 'arthropod'],
    'insect': ['insect', 'arthropod'],
    'moth': ['moth', 'insect', 'arthropod'],
    'bee': ['bee', 'insect', 'arthropod'],
    'spider': ['spider', 'arachnid', 'arthropod'],
    'frog': ['frog', 'amphibian'],
    'axolotl': ['axolotl', 'amphibian'],
    'robot': ['robot', 'machine', 'mechanical'],
    'cyborg': ['cyborg', 'robot', 'machine'],
    'mech': ['mecha', 'robot', 'machine'],
    'protogen': ['protogen', 'cyborg'],
    'synth': ['synth_(vader-san)', 'robot'],
    'slime': ['goo_creature', 'slime'],
    'goo': ['goo_creature', 'slime'],
    'ghost': ['ghost', 'undead'],
    'skeleton': ['skeleton', 'undead'],
    'zombie': ['zombie', 'undead'],
    'demon': ['demon', 'horn'],
    'devil': ['demon', 'horn'],
    'angel': ['angel', 'feathered_wings', 'halo'],
    'vampire': ['vampire', 'fangs'],
    'werewolf': ['werewolf', 'wolf'],
    'centaur': ['centaur', 'taur'],
    'taur': ['taur'],
    'mermaid': ['merfolk', 'marine'],
    'pokemon': ['pokemon_(species)'],
    'digimon': ['digimon_(species)'],

    // Counts, gender, body types
    'alone': ['solo'],
    'single': ['solo'],
    'one': ['solo'],
    'solo': ['solo'],
    'two': ['duo'],
    'pair': ['duo'],
    'couple': ['duo', 'romantic'],
    'three': ['trio'],
    'many': ['group'],
    'crowd': ['group', 'crowd'],
    'several': ['group'],
    'boy': ['male'],
    'guy': ['male'],
    'man': ['male'],
    'men': ['male'],
    'girl': ['female'],
    'woman': ['female'],
    'women': ['female'],
    'lady': ['female'],
    'nonbinary': ['ambiguous_gender', 'andromorph', 'gynomorph'],
    'enby': ['ambiguous_gender'],
    'femboy': ['girly', 'male'],
    'tomboy': ['tomboy', 'female'],
    'muscular': ['muscular', 'big_muscles'],
    'buff': ['muscular', 'big_muscles'],
    'ripped': ['muscular', 'abs'],
    'chubby': ['slightly_chubby', 'overweight', 'plump'],
    'plump': ['plump', 'overweight', 'curvy'],
    'fat': ['overweight', 'obese', 'belly'],
    'thick': ['wide_hips', 'thick_thighs', 'curvy'],
    'thicc': ['wide_hips', 'thick_thighs', 'curvy'],
    'curvy': ['curvy', 'wide_hips'],
    'skinny': ['slim', 'slender'],
    'slim': ['slim', 'slender'],
    'tall': ['tall', 'size_difference'],
    'short': ['short', 'size_difference'],
    'giant': ['macro', 'giant', 'size_difference'],
    'tiny': ['micro', 'size_difference'],
    'fluffy': ['fluffy', 'fur', 'tuft'],
    'fuzzy': ['fluffy', 'fur'],

    // Expressions & emotions
    'happy': ['happy', 'smile'],
    'smile': ['smile', 'happy'],
    'smiling': ['smile', 'happy', 'open_smile'],
    'grin': ['grin', 'smile', 'teeth'],
    'grinning': ['grin', 'smile'],
    'laugh': ['laugh', 'happy', 'open_mouth'],
    'laughing': ['laugh', 'happy'],
    'cute': ['cute', 'adorable'],
    'adorable': ['cute'],
    'sad': ['sad', 'frown'],
    'crying': ['crying', 'tears', 'sad'],
    'tears': ['tears', 'crying'],
    'angry': ['angry', 'frown', 'glaring'],
    'mad': ['angry', 'frown'],
    'furious': ['angry', 'rage'],
    'annoyed': ['annoyed', 'frown'],
    'scared': ['scared', 'fear', 'nervous'],
    'afraid': ['scared', 'fear'],
    'nervous': ['nervous', 'sweatdrop', 'worried'],
    'worried': ['worried', 'nervous'],
    'shy': ['shy', 'blush', 'embarrassed'],
    'embarrassed': ['embarrassed', 'blush'],
    'blush': ['blush'],
    'blushing': ['blush'],
    'surprised': ['surprised', 'wide_eyed'],
    'shocked': ['shocked', 'surprised', 'wide_eyed'],
    'smug': ['smug', 'smirk'],
    'smirk': ['smirk', 'smug'],
    'cocky': ['smug', 'confident'],
    'wink': ['wink', 'one_eye_closed'],
    'winking': ['wink', 'one_eye_closed'],
    'sleepy': ['sleepy', 'tired', 'half-closed_eyes'],
    'tired': ['tired', 'sleepy', 'bags_under_eyes'],
    'sleeping': ['sleeping', 'eyes_closed'],
    'asleep': ['sleeping', 'eyes_closed'],
    'yawn': ['yawning', 'open_mouth'],
    'yawning': ['yawning', 'open_mouth'],
    'confused': ['confused', 'raised_eyebrow'],
    'puzzled': ['confused'],
    'serious': ['serious', 'neutral_expression'],
    'calm': ['calm', 'relaxed'],
    'relaxed': ['relaxed', 'calm'],
    'flirty': ['seductive', 'bedroom_eyes'],
    'seductive': ['seductive', 'bedroom_eyes'],

    // Poses, camera & actions
    'camera': ['looking_at_viewer', 'eye_contact'],
    'viewer': ['looking_at_viewer'],
    'facing': ['front_view', 'looking_at_viewer'],
    'side': ['side_view', 'profile'],
    'profile': ['profile', 'side_view'],
    'behind': ['from_behind', 'rear_view'],
    'rear': ['rear_view', 'from_behind'],
    'closeup': ['close-up', 'portrait'],
    'face': ['portrait', 'headshot_portrait', 'close-up'],
    'headshot': ['headshot_portrait', 'portrait'],
    'icon': ['icon', 'headshot_portrait'],
    'avatar': ['icon', 'headshot_portrait'],
    'portrait': ['portrait', 'bust_portrait'],
    'sitting': ['sitting'],
    'seated': ['sitting'],
    'standing': ['standing'],
    'lying': ['lying', 'on_back', 'on_side'],
    'laying': ['lying', 'on_back', 'on_side'],
    'kneeling': ['kneeling'],
    'crouching': ['crouching', 'squatting'],
    'squatting': ['squatting', 'crouching'],
    'running': ['running', 'action_pose'],
    'walking': ['walking'],
    'jumping': ['jumping', 'midair'],
    'flying': ['flying', 'wings', 'midair'],
    'swimming': ['swimming', 'water'],
    'dancing': ['dancing'],
    'hug': ['hug', 'embracing'],
    'hugging': ['hug', 'embracing', 'duo'],
    'cuddle': ['cuddling', 'hug'],
    'cuddling': ['cuddling', 'hug', 'duo'],
    'kiss': ['kissing', 'duo'],
    'kissing': ['kissing', 'duo'],
    'waving': ['waving', 'hand_gesture'],
    'pointing': ['pointing', 'hand_gesture'],
    'holding': ['holding_object'],
    'eating': ['eating', 'food'],
    'drinking': ['drinking', 'beverage'],
    'reading': ['reading', 'book'],
    'gaming': ['video_games', 'game_controller'],
    'fighting': ['fighting', 'combat', 'action_pose'],
    'selfie': ['selfie', 'smartphone'],
    'mirror': ['mirror', 'reflection'],

    // Clothing & accessories
    'clothes': ['clothed', 'clothing'],
    'clothed': ['clothed', 'clothing'],
    'dressed': ['clothed', 'clothing'],
    'outfit': ['clothed', 'clothing'],
    'naked': ['nude'],
    'nude': ['nude'],
    'unclothed': ['nude'],
    'shirt': ['shirt', 'topwear', 'clothed'],
    'tshirt': ['t-shirt', 'shirt', 'topwear'],
    'tee': ['t-shirt', 'shirt'],
    'hoodie': ['hoodie', 'topwear', 'clothed'],
    'sweater': ['sweater', 'topwear', 'clothed'],
    'jacket': ['jacket', 'outerwear', 'clothed'],
    'coat': ['coat', 'outerwear', 'clothed'],
    'vest': ['vest', 'topwear'],
    'suit': ['suit', 'formal_wear'],
    'tuxedo': ['tuxedo', 'suit', 'formal_wear'],
    'pants': ['pants', 'bottomwear'],
    'jeans': ['jeans', 'pants', 'bottomwear'],
    'shorts': ['shorts', 'bottomwear'],
    'skirt': ['skirt', 'bottomwear'],
    'dress': ['dress', 'clothed'],
    'gown': ['dress', 'formal_wear'],
    'underwear': ['underwear'],
    'panties': ['panties', 'underwear'],
    'boxers': ['boxers_(clothing)', 'underwear'],
    'briefs': ['briefs', 'underwear'],
    'bra': ['bra', 'underwear'],
    'lingerie': ['lingerie', 'underwear'],
    'swimsuit': ['swimwear', 'one-piece_swimsuit'],
    'bikini': ['bikini', 'swimwear'],
    'shoes': ['shoes', 'footwear'],
    'sneakers': ['sneakers', 'shoes', 'footwear'],
    'boots': ['boots', 'footwear'],
    'socks': ['socks', 'legwear'],
    'stockings': ['stockings', 'legwear'],
    'barefoot': ['barefoot', 'feet'],
    'glasses': ['glasses', 'eyewear'],
    'sunglasses': ['sunglasses', 'eyewear'],
    'hat': ['hat', 'headwear'],
    'cap': ['baseball_cap', 'hat', 'headwear'],
    'beanie': ['beanie', 'hat', 'headwear'],
    'crown': ['crown', 'headwear'],
    'collar': ['collar', 'neckwear'],
    'scarf': ['scarf', 'neckwear'],
    'tie': ['necktie', 'neckwear'],
    'choker': ['choker', 'collar'],
    'necklace': ['necklace', 'jewelry'],
    'earring': ['ear_piercing', 'earrings', 'jewelry'],
    'earrings': ['ear_piercing', 'earrings', 'jewelry'],
    'piercing': ['piercing', 'jewelry'],
    'jewelry': ['jewelry'],
    'ring': ['ring', 'jewelry'],
    'bracelet': ['bracelet', 'jewelry'],
    'gloves': ['gloves', 'handwear'],
    'cape': ['cape', 'cloak'],
    'cloak': ['cloak', 'cape'],
    'armor': ['armor', 'medieval'],
    'knight': ['armor', 'sword', 'medieval'],
    'maid': ['maid_uniform', 'apron'],
    'uniform': ['uniform', 'clothed'],
    'backpack': ['backpack', 'bag'],
    'headphones': ['headphones'],
    'bandana': ['bandana', 'neckwear'],

    // Props & objects
    'sword': ['sword', 'weapon', 'melee_weapon'],
    'blade': ['sword', 'weapon'],
    'knife': ['knife', 'weapon'],
    'gun': ['gun', 'firearm', 'weapon'],
    'bow': ['bow_(weapon)', 'weapon'],
    'staff': ['staff', 'magic'],
    'phone': ['smartphone', 'cellphone'],
    'smartphone': ['smartphone', 'cellphone'],
    'coffee': ['coffee', 'mug', 'beverage'],
    'tea': ['tea', 'cup', 'beverage'],
    'drink': ['beverage', 'cup'],
    'food': ['food'],
    'pizza': ['pizza', 'food'],
    'cake': ['cake', 'food', 'dessert'],
    'book': ['book'],
    'guitar': ['guitar', 'musical_instrument'],
    'flower': ['flower', 'plant'],
    'flowers': ['flower', 'plant'],
    'car': ['car', 'vehicle'],
    'bike': ['bicycle', 'motorcycle', 'vehicle'],
    'motorcycle': ['motorcycle', 'vehicle'],
    'bed': ['bed', 'bedroom', 'furniture'],
    'couch': ['couch', 'furniture'],
    'sofa': ['couch', 'furniture'],
    'chair': ['chair', 'furniture'],
    'pillow': ['pillow', 'bed'],
    'blanket': ['blanket', 'bed'],

    // Settings, environments & weather
    'woods': ['forest', 'tree', 'outside'],
    'forest': ['forest', 'tree', 'outside'],
    'trees': ['tree', 'forest', 'outside'],
    'tree': ['tree', 'outside', 'nature'],
    'jungle': ['jungle', 'forest', 'outside'],
    'nature': ['nature', 'outside'],
    'grass': ['grass', 'outside', 'nature'],
    'mountain': ['mountain', 'outside', 'landscape'],
    'mountains': ['mountain', 'outside', 'landscape'],
    'beach': ['beach', 'ocean', 'sand', 'outside'],
    'ocean': ['ocean', 'water', 'outside'],
    'sea': ['ocean', 'water', 'seaside'],
    'water': ['water', 'wet'],
    'wet': ['wet', 'water'],
    'pool': ['swimming_pool', 'water'],
    'lake': ['lake', 'water', 'outside'],
    'river': ['river', 'water', 'outside'],
    'city': ['city', 'urban', 'building'],
    'street': ['street', 'urban', 'city'],
    'urban': ['urban', 'city'],
    'building': ['building', 'architecture'],
    'indoor': ['inside'],
    'indoors': ['inside'],
    'inside': ['inside'],
    'outdoor': ['outside'],
    'outdoors': ['outside'],
    'outside': ['outside'],
    'room': ['inside', 'bedroom'],
    'bedroom': ['bedroom', 'bed', 'inside'],
    'kitchen': ['kitchen', 'inside'],
    'bathroom': ['bathroom', 'inside'],
    'house': ['house', 'building'],
    'cafe': ['cafe', 'inside'],
    'bar': ['bar', 'tavern', 'inside'],
    'school': ['school', 'classroom'],
    'gym': ['gym', 'inside'],
    'night': ['night', 'dark', 'moon'],
    'midnight': ['night', 'dark'],
    'moon': ['moon', 'night', 'night_sky'],
    'stars': ['stars', 'night_sky', 'night'],
    'space': ['outer_space', 'stars', 'galaxy'],
    'galaxy': ['galaxy', 'outer_space', 'stars'],
    'day': ['day', 'outside', 'sky'],
    'sunny': ['sunlight', 'day', 'outside'],
    'sun': ['sun', 'sunlight', 'sky'],
    'sky': ['sky', 'clouds', 'outside'],
    'clouds': ['clouds', 'sky'],
    'sunset': ['sunset', 'orange_sky', 'dusk'],
    'sunrise': ['sunrise', 'dawn', 'sky'],
    'rain': ['rain', 'wet', 'weather'],
    'raining': ['rain', 'wet'],
    'snow': ['snow', 'winter', 'cold'],
    'snowing': ['snow', 'winter'],
    'winter': ['winter', 'snow', 'cold'],
    'summer': ['summer', 'warm'],
    'autumn': ['autumn', 'falling_leaves'],
    'fall': ['autumn', 'falling_leaves'],
    'spring': ['spring_(season)', 'flower'],
    'fire': ['fire', 'flames'],
    'flames': ['fire', 'flames'],
    'smoke': ['smoke'],
    'magic': ['magic', 'glowing'],
    'glow': ['glowing', 'bioluminescence'],
    'glowing': ['glowing', 'bioluminescence'],
    'shiny': ['glossy', 'shiny'],
    'glossy': ['glossy'],
    'neon': ['neon', 'glowing', 'cyberpunk'],
    'cyberpunk': ['cyberpunk', 'sci-fi', 'neon'],
    'scifi': ['sci-fi', 'futuristic'],
    'fantasy': ['fantasy', 'medieval', 'magic'],
    'dark': ['dark', 'shadow', 'low-key_lighting'],
    'shadow': ['shadow', 'dark'],
    'shadows': ['shadow', 'dark'],
    'bright': ['bright', 'sunlight'],
    'colorful': ['colorful', 'rainbow'],
    'pastel': ['pastel_colors'],
    'bg': ['simple_background', 'detailed_background', 'white_background'],
    'background': ['simple_background', 'detailed_background', 'abstract_background'],
    'plain': ['simple_background', 'white_background'],
    'transparent': ['transparent_background'],

    // Art styles, mediums & meta
    'sketch': ['sketch', 'rough_sketch'],
    'doodle': ['sketch', 'doodle'],
    'drawing': ['traditional_media_(artwork)', 'sketch', 'digital_media_(artwork)'],
    'lineart': ['line_art', 'monochrome'],
    'wip': ['work_in_progress', 'sketch'],
    'painting': ['digital_painting_(artwork)', 'painting_(artwork)'],
    'painted': ['digital_painting_(artwork)', 'painterly'],
    'watercolor': ['watercolor_(artwork)', 'traditional_media_(artwork)'],
    'pencil': ['graphite_(artwork)', 'colored_pencil_(artwork)', 'traditional_media_(artwork)'],
    'comic': ['comic', 'multi_panel', 'speech_bubble'],
    'manga': ['manga', 'comic', 'monochrome'],
    'panel': ['multi_panel', 'comic'],
    'text': ['english_text', 'text', 'dialogue'],
    'dialogue': ['dialogue', 'speech_bubble', 'text'],
    'anime': ['anime_style'],
    'cartoon': ['western_style', 'toony'],
    'toony': ['toony', 'cartoon'],
    'chibi': ['chibi', 'cute'],
    'realistic': ['realistic', 'semi-realistic'],
    'pixel': ['pixel_(artwork)'],
    '3d': ['3d_(artwork)'],
    'cgi': ['3d_(artwork)'],
    'animation': ['animated', 'loop'],
    'animated': ['animated'],
    'gif': ['animated', 'loop'],
    'video': ['video', 'animated', 'webm'],
    'sound': ['sound', 'video'],
    'audio': ['sound'],
    'ref': ['reference_sheet', 'model_sheet'],
    'reference': ['reference_sheet', 'model_sheet'],
    'refsheet': ['reference_sheet'],
    'wallpaper': ['wallpaper', 'widescreen'],
    'wide': ['widescreen', '16:9'],
    'signature': ['signature', 'artist_name'],
    'watermark': ['watermark', 'signature'],
    'border': ['border', 'frame'],
    'frame': ['frame', 'border'],
    'monochrome': ['monochrome', 'greyscale'],
    'greyscale': ['greyscale', 'monochrome'],
    'grayscale': ['greyscale', 'monochrome'],

    // Anatomy & markings
    'tail': ['tail', 'big_tail', 'fluffy_tail'],
    'ears': ['ears', 'big_ears', 'pointed_ears'],
    'horn': ['horn', 'curved_horn'],
    'horns': ['horn', 'curved_horn'],
    'antlers': ['antlers'],
    'wings': ['wings', 'feathered_wings', 'membranous_wings'],
    'claws': ['claws'],
    'paws': ['paws', 'pawpads'],
    'beans': ['pawpads', 'paws'],
    'fangs': ['fangs', 'teeth'],
    'teeth': ['teeth', 'fangs'],
    'tongue': ['tongue', 'tongue_out'],
    'snout': ['muzzle'],
    'muzzle': ['muzzle'],
    'mane': ['mane'],
    'whiskers': ['whiskers'],
    'scales': ['scales', 'scalie'],
    'feathers': ['feathers', 'avian'],
    'eyes': ['eyes', 'looking_at_viewer'],
    'hair': ['hair', 'long_hair', 'short_hair'],
    'fur': ['fur', 'fluffy'],
    'freckles': ['freckles'],
    'scar': ['scar'],
    'scars': ['scar'],
    'tattoo': ['tattoo', 'markings'],
    'stripes': ['stripes', 'striped_fur', 'markings'],
    'spots': ['spots', 'spotted_fur', 'markings'],
    'markings': ['markings', 'multicolored_fur'],
    'wingspan': ['spread_wings', 'wings'],
  };

  /// Common color/modifier adjectives that combine naturally with body/object
  /// nouns into canonical e621 compound tags (e.g. `"blue eyes"` -> `blue_eyes`).
  static const Set<String> compoundAdjectives = {
    'red',
    'blue',
    'green',
    'yellow',
    'orange',
    'purple',
    'pink',
    'black',
    'white',
    'grey',
    'gray',
    'brown',
    'blonde',
    'golden',
    'silver',
    'teal',
    'cyan',
    'crimson',
    'dark',
    'light',
    'bright',
    'pale',
    'glowing',
    'fluffy',
    'long',
    'short',
    'big',
    'small',
    'huge',
    'large',
    'thick',
    'thin',
    'curly',
    'messy',
    'spiky',
    'striped',
    'spotted',
    'multicolored',
    'two_tone',
    'wet',
    'open',
    'closed',
    'simple',
    'detailed',
    'abstract',
    'transparent',
  };

  static const Set<String> compoundNouns = {
    'eyes',
    'hair',
    'fur',
    'scales',
    'feathers',
    'skin',
    'tail',
    'ears',
    'wings',
    'horns',
    'horn',
    'claws',
    'paws',
    'pawpads',
    'tongue',
    'nose',
    'mane',
    'background',
    'sky',
    'shirt',
    'hoodie',
    'jacket',
    'sweater',
    'dress',
    'skirt',
    'shorts',
    'pants',
    'jeans',
    'socks',
    'stockings',
    'gloves',
    'boots',
    'shoes',
    'hat',
    'collar',
    'scarf',
    'bikini',
    'underwear',
    'glasses',
    'smile',
    'mouth',
    'markings',
    'stripes',
    'spots',
    'body',
  };

  static const Map<String, String> _irregularStems = {
    'wolves': 'wolf',
    'foxes': 'fox',
    'puppies': 'puppy',
    'kitties': 'kitty',
    'bunnies': 'bunny',
    'berries': 'berry',
    'gray': 'grey',
    'grey': 'gray',
  };

  /// Lazily pre-indexed phrases sorted longest-first so neither `searchLocal`
  /// nor `translatePhraseToQuery` re-sorts or compiles regexes per keystroke.
  static final List<_IndexedPhrase> _phrasesByLength = _buildPhrasesByLength();

  /// Lazily built first-word -> longest-first phrases index for O(words)
  /// multi-word phrase discovery without scanning all entries.
  static final Map<String, List<_IndexedPhrase>> _phrasesByFirstWord =
      _buildPhrasesByFirstWord();

  /// Lazily built 3-char prefix index over [wordMap] so prefix concept lookups
  /// touch only a tiny bucket instead of scanning every dictionary word.
  static final Map<String, List<MapEntry<String, List<String>>>>
  _wordMapByPrefix3 = _buildWordMapByPrefix3();

  static List<_IndexedPhrase> _buildPhrasesByLength() {
    final sorted = phraseMap.entries.toList(growable: false)
      ..sort((a, b) => b.key.length.compareTo(a.key.length));
    return List<_IndexedPhrase>.unmodifiable([
      for (var i = 0; i < sorted.length; i++)
        _IndexedPhrase(
          phrase: sorted[i].key,
          words: List<String>.unmodifiable(sorted[i].key.split(' ')),
          tags: sorted[i].value,
          rank: i,
        ),
    ]);
  }

  static Map<String, List<_IndexedPhrase>> _buildPhrasesByFirstWord() {
    final buckets = <String, List<_IndexedPhrase>>{};
    for (final item in _phrasesByLength) {
      if (item.words.isEmpty) continue;
      (buckets[item.words.first] ??= <_IndexedPhrase>[]).add(item);
    }
    return Map<String, List<_IndexedPhrase>>.unmodifiable({
      for (final entry in buckets.entries)
        entry.key: List<_IndexedPhrase>.unmodifiable(entry.value),
    });
  }

  static Map<String, List<MapEntry<String, List<String>>>>
  _buildWordMapByPrefix3() {
    final buckets = <String, List<MapEntry<String, List<String>>>>{};
    for (final entry in wordMap.entries) {
      if (entry.key.length < 3) continue;
      final prefix = entry.key.substring(0, 3);
      (buckets[prefix] ??= <MapEntry<String, List<String>>>[]).add(entry);
    }
    return Map<String, List<MapEntry<String, List<String>>>>.unmodifiable({
      for (final entry in buckets.entries)
        entry.key: List<MapEntry<String, List<String>>>.unmodifiable(
          entry.value,
        ),
    });
  }

  /// Returns pre-indexed phrases starting with [firstWord] (longest-first),
  /// or `null` if no phrase begins with [firstWord].
  static List<_IndexedPhrase>? _phrasesStartingWith(String firstWord) =>
      _phrasesByFirstWord[firstWord];

  /// Returns the pre-indexed [wordMap] bucket sharing the first 3 characters of
  /// [word], or `null` if [word] is shorter than 3 chars or has no bucket.
  static List<MapEntry<String, List<String>>>? _wordPrefixBucket(String word) {
    if (word.length < 3) return null;
    return _wordMapByPrefix3[word.substring(0, 3)];
  }

  /// Returns whether [word] is a conversational filler word.
  static bool isStopWord(String word) => _stopWords.contains(word);

  /// Lightweight English stemmer for matching plurals/participles in our
  /// concept dictionary (`wolves` -> `wolf`, `foxes` -> `fox`, `hugging` -> `hug`).
  static List<String> stemVariants(String word) {
    final irregular = _irregularStems[word];
    final maybePlural =
        word.length > 3 && word.endsWith('s') && !word.endsWith('ss');
    final maybeIng = word.length > 5 && word.endsWith('ing');
    if (irregular == null && !maybePlural && !maybeIng) {
      return [word];
    }

    final variants = <String>{word};
    if (irregular != null) {
      variants.add(irregular);
    }

    if (word.length > 4 && word.endsWith('ies')) {
      variants.add('${word.substring(0, word.length - 3)}y');
    } else if (word.length > 4 && word.endsWith('es')) {
      variants.add(word.substring(0, word.length - 2));
    } else if (maybePlural) {
      variants.add(word.substring(0, word.length - 1));
    }

    if (maybeIng) {
      final base = word.substring(0, word.length - 3);
      variants.add(base);
      variants.add('${base}e');
      if (base.length >= 2 && base[base.length - 1] == base[base.length - 2]) {
        variants.add(base.substring(0, base.length - 1));
      }
    }
    return variants.toList(growable: false);
  }

  /// Looks up canonical e621 tag candidates for a single token [rawToken]
  /// (used for sub-millisecond inline autocomplete enrichment).
  static List<String> lookupTokenConcepts(String rawToken) {
    var clean = rawToken.trim().toLowerCase();
    if (clean.isEmpty) return const [];
    if (clean.contains('_')) {
      clean = clean.replaceAll('_', ' ');
    }
    final out = <String>{};

    if (clean.contains(' ')) {
      final directPhrase = phraseMap[clean];
      if (directPhrase != null) out.addAll(directPhrase);
    }

    for (final variant in stemVariants(clean)) {
      final direct = wordMap[variant];
      if (direct != null) out.addAll(direct);
    }

    // Prefix concept match for 3+ character tokens (e.g. "hood" -> hoodie).
    if (out.isEmpty && clean.length >= 3) {
      final bucket = _wordPrefixBucket(clean);
      if (bucket != null) {
        for (final entry in bucket) {
          if (entry.key.startsWith(clean)) {
            out.addAll(entry.value);
            if (out.length >= 8) break;
          }
        }
      }
    }
    return out.isEmpty ? const [] : out.toList(growable: false);
  }
}

class _IndexedPhrase {
  const _IndexedPhrase({
    required this.phrase,
    required this.words,
    required this.tags,
    required this.rank,
  });

  final String phrase;
  final List<String> words;
  final List<String> tags;
  final int rank;
}

class _OptionalTag {
  const _OptionalTag(this.value);

  final TagSuggestion? value;
}

class _LruCache<K, V> {
  _LruCache(this.capacity);

  final int capacity;
  final LinkedHashMap<K, V> _entries = LinkedHashMap<K, V>();

  V? get(K key) {
    final value = _entries.remove(key);
    if (value == null) return null;
    _entries[key] = value;
    return value;
  }

  void put(K key, V value) {
    _entries.remove(key);
    _entries[key] = value;
    if (_entries.length > capacity) {
      _entries.remove(_entries.keys.first);
    }
  }

  void clear() => _entries.clear();
}

/// Unified semantic tag search engine combining:
/// 1. Instant offline plain-English concept & compound-tag synthesis
/// 2. Local SQLite `tags` + `tag_aliases` + word-boundary matching
/// 3. Optional online e621 Wiki definition search (`GET /wiki_pages.json`) and
///    server-side trigram fuzzy matching (`GET /tags.json?search[fuzzy_name_matches]=...`)
class SemanticTagSearchService {
  SemanticTagSearchService({
    required this.apiClient,
    this.tagDatabaseRepository,
  });

  static const int _queryCacheCapacity = 64;
  static const int _resolveCacheCapacity = 512;
  static const int _prefixCacheCapacity = 256;
  static const int _wordMatchCacheCapacity = 128;
  static const int _maxWordBoundaryScansPerQuery = 3;

  static final RegExp _whitespaceRegex = RegExp(r'\s+');
  static final RegExp _sentenceNoiseRegex = RegExp(r"[^a-z0-9\-']+");
  static final RegExp _tagEdgePunctRegex = RegExp(
    r'^[\s#"\x27`•\-*]+|[\s,".\x27`;]+$',
  );
  static final RegExp _multiUnderscoreRegex = RegExp(r'_+');
  static final RegExp _edgeUnderscoreRegex = RegExp(r'^_+|_+$');

  final E621ApiClient apiClient;
  final TagDatabaseRepository? tagDatabaseRepository;

  final _LruCache<String, SemanticQueryTranslation> _translationCache =
      _LruCache<String, SemanticQueryTranslation>(_queryCacheCapacity);
  final _LruCache<String, List<SemanticTagMatch>> _localSearchCache =
      _LruCache<String, List<SemanticTagMatch>>(_queryCacheCapacity);
  final _LruCache<String, _OptionalTag> _resolveCache =
      _LruCache<String, _OptionalTag>(_resolveCacheCapacity);
  final _LruCache<String, List<TagSuggestion>> _prefixCache =
      _LruCache<String, List<TagSuggestion>>(_prefixCacheCapacity);
  final _LruCache<String, List<TagSuggestion>> _wordMatchCache =
      _LruCache<String, List<TagSuggestion>>(_wordMatchCacheCapacity);

  String _cachedDbEpoch = '';

  bool get hasLocalDatabase =>
      tagDatabaseRepository?.hasOpenLocalDatabase == true;

  /// Clears all in-memory memoization caches.
  void clearCache() {
    _translationCache.clear();
    _localSearchCache.clear();
    _resolveCache.clear();
    _prefixCache.clear();
    _wordMatchCache.clear();
  }

  bool _syncCacheWithDatabase() {
    final dbRepo = tagDatabaseRepository;
    final hasDb = dbRepo != null && dbRepo.hasOpenLocalDatabase;
    final epoch = hasDb
        ? '${dbRepo.state.tagCount}:${dbRepo.state.aliasCount}:${dbRepo.state.lastSyncedAt?.millisecondsSinceEpoch ?? 0}'
        : 'none';
    if (epoch != _cachedDbEpoch) {
      _cachedDbEpoch = epoch;
      clearCache();
    }
    return hasDb;
  }

  TagSuggestion? _resolveLocalTagCached(String candidate) {
    final dbRepo = tagDatabaseRepository;
    if (dbRepo == null || !dbRepo.hasOpenLocalDatabase) return null;
    final key = _normalizeTagCandidate(candidate);
    if (key.isEmpty) return null;
    final cached = _resolveCache.get(key);
    if (cached != null) return cached.value;
    final resolved = dbRepo.resolveLocalTag(key);
    _resolveCache.put(key, _OptionalTag(resolved));
    return resolved;
  }

  List<TagSuggestion> _searchPrefixCached(String word, {required int limit}) {
    final dbRepo = tagDatabaseRepository;
    if (dbRepo == null || !dbRepo.hasOpenLocalDatabase) return const [];
    final key = '$limit|$word';
    final cached = _prefixCache.get(key);
    if (cached != null) return cached;
    final hits = List<TagSuggestion>.unmodifiable(
      dbRepo.searchLocal(word, limit: limit),
    );
    _prefixCache.put(key, hits);
    return hits;
  }

  List<TagSuggestion> _searchWordMatchesCached(
    String word, {
    int? category,
    required int limit,
  }) {
    final dbRepo = tagDatabaseRepository;
    if (dbRepo == null || !dbRepo.hasOpenLocalDatabase) return const [];
    final key = '$category|$limit|$word';
    final cached = _wordMatchCache.get(key);
    if (cached != null) return cached;
    final hits = List<TagSuggestion>.unmodifiable(
      dbRepo.searchWordMatchesLocal(word, category: category, limit: limit),
    );
    _wordMatchCache.put(key, hits);
    return hits;
  }

  /// Fast O(log N) inline semantic expansion for autocomplete dropdowns when
  /// standard prefix matches are sparse or empty.
  List<TagSuggestion> expandInlineSuggestions(
    String rawToken, {
    int limit = 10,
    Set<String> excludeCanonical = const {},
  }) {
    final clean = rawToken.trim().toLowerCase();
    if (clean.length < 2) return const [];

    final concepts = SemanticTagDictionary.lookupTokenConcepts(clean);
    if (concepts.isEmpty) return const [];

    final hasDb = _syncCacheWithDatabase();
    final results = <TagSuggestion>[];
    final seen = <String>{...excludeCanonical};

    for (final conceptTag in concepts) {
      if (results.length >= limit) break;
      if (hasDb) {
        final resolved = _resolveLocalTagCached(conceptTag);
        if (resolved != null && seen.add(resolved.name)) {
          results.add(
            TagSuggestion(
              id: resolved.id,
              name: resolved.name,
              category: resolved.category,
              postCount: resolved.postCount,
              antecedentName: resolved.antecedentName ?? '≈ $clean',
            ),
          );
        }
      } else if (seen.add(conceptTag)) {
        results.add(
          TagSuggestion(
            id: 0,
            name: conceptTag,
            category: 0,
            postCount: 0,
            antecedentName: '≈ $clean',
          ),
        );
      }
    }
    return results;
  }

  /// Instant offline semantic tag search across plain-English phrases,
  /// compound tag synthesis (`blue eyes` -> `blue_eyes`), concept synonyms,
  /// aliases, and SQLite word-boundary matches.
  List<SemanticTagMatch> searchLocal(
    String rawQuery, {
    int? categoryFilter,
    int limit = 30,
  }) {
    final hasDb = _syncCacheWithDatabase();
    final normalizedSentence = _normalizeSentence(rawQuery);
    if (normalizedSentence.isEmpty) return const [];
    return _searchLocalNormalized(
      normalizedSentence,
      hasDb: hasDb,
      categoryFilter: categoryFilter,
      limit: limit,
      includeWordBoundaryDbScan: true,
    );
  }

  /// Phase 1 (sub-millisecond) local semantic search using only dictionary
  /// concepts, phrase rules, exact/alias resolution, and indexed B-tree prefix
  /// lookups (skipping full-table `LIKE` word-boundary scans).
  List<SemanticTagMatch> searchLocalInstant(
    String rawQuery, {
    int? categoryFilter,
    int limit = 30,
  }) {
    final hasDb = _syncCacheWithDatabase();
    final normalizedSentence = _normalizeSentence(rawQuery);
    if (normalizedSentence.isEmpty) return const [];
    return _searchLocalNormalized(
      normalizedSentence,
      hasDb: hasDb,
      categoryFilter: categoryFilter,
      limit: limit,
      includeWordBoundaryDbScan: false,
    );
  }

  /// Phase 2 async local semantic search that offloads uncached SQLite
  /// word-boundary/substring `LIKE` scans onto a background isolate before
  /// assembling the merged ranked match list.
  Future<List<SemanticTagMatch>> searchLocalAsync(
    String rawQuery, {
    int? categoryFilter,
    int limit = 30,
  }) async {
    final hasDb = _syncCacheWithDatabase();
    final normalizedSentence = _normalizeSentence(rawQuery);
    if (normalizedSentence.isEmpty || limit <= 0) return const [];

    final fullCacheKey = '$categoryFilter|$limit|1|$normalizedSentence';
    final fullCached = _localSearchCache.get(fullCacheKey);
    if (fullCached != null) return fullCached;

    final dbRepo = tagDatabaseRepository;
    if (hasDb && dbRepo != null) {
      final targets = _extractWordScanTargets(normalizedSentence);
      final uncached = <String>[];
      final seen = <String>{};
      for (final word in targets) {
        if (!seen.add(word)) continue;
        final cacheKey = '$categoryFilter|10|$word';
        if (_wordMatchCache.get(cacheKey) == null) {
          uncached.add(word);
        }
      }

      if (uncached.isNotEmpty) {
        final epochBefore = _cachedDbEpoch;
        final batch = await dbRepo.searchWordMatchesBatchAsync(
          uncached,
          category: categoryFilter,
          limit: 10,
        );
        final stillHasDb = _syncCacheWithDatabase();
        if (stillHasDb && _cachedDbEpoch == epochBefore) {
          for (final word in uncached) {
            final hits = batch[word] ?? const <TagSuggestion>[];
            _wordMatchCache.put(
              '$categoryFilter|10|$word',
              List<TagSuggestion>.unmodifiable(hits),
            );
          }
        }
      }
    }

    return _searchLocalNormalized(
      normalizedSentence,
      hasDb: _syncCacheWithDatabase(),
      categoryFilter: categoryFilter,
      limit: limit,
      includeWordBoundaryDbScan: true,
    );
  }

  static List<String> _extractWordScanTargets(String normalizedSentence) {
    final rawWords = normalizedSentence.split(' ');
    final keywords = <String>[
      for (final w in rawWords)
        if (!SemanticTagDictionary.isStopWord(w) && w.length >= 2) w,
    ];
    final effectiveKeywords = keywords.isNotEmpty ? keywords : rawWords;
    final targets = <String>[];
    for (final word in effectiveKeywords.take(8)) {
      if (word.length >= 3) {
        targets.add(word);
        if (targets.length >= _maxWordBoundaryScansPerQuery) break;
      }
    }
    return targets;
  }

  List<SemanticTagMatch> _searchLocalNormalized(
    String normalizedSentence, {
    required bool hasDb,
    int? categoryFilter,
    required int limit,
    required bool includeWordBoundaryDbScan,
  }) {
    if (normalizedSentence.isEmpty || limit <= 0) return const [];

    final cacheKey =
        '$categoryFilter|$limit|${includeWordBoundaryDbScan ? 1 : 0}|$normalizedSentence';
    final cached = _localSearchCache.get(cacheKey);
    if (cached != null) return cached;

    final matchesByTag = <String, SemanticTagMatch>{};

    void recordCandidate(
      String candidateTag, {
      required double score,
      required String reason,
      String? description,
      bool isWiki = false,
      TagSuggestion? preResolved,
    }) {
      TagSuggestion? resolved = preResolved;
      if (resolved == null) {
        if (hasDb) {
          resolved = _resolveLocalTagCached(candidateTag);
        } else {
          final cleanName = _normalizeTagCandidate(candidateTag);
          if (cleanName.isNotEmpty) {
            resolved = TagSuggestion(
              id: 0,
              name: cleanName,
              category: 0,
              postCount: 0,
            );
          }
        }
      }
      if (resolved == null) return;
      if (categoryFilter != null && resolved.category != categoryFilter) return;

      final existing = matchesByTag[resolved.name];
      if (existing == null) {
        matchesByTag[resolved.name] = SemanticTagMatch(
          tag: resolved,
          score: score,
          matchReason: reason,
          description: description,
          isWikiMatch: isWiki,
        );
      } else {
        // Multi-signal hit boosts score so tags matching several words rise up.
        final boosted =
            math.max(existing.score, score) +
            math.min(existing.score, score) * 0.35;
        final nextReason = score > existing.score
            ? reason
            : existing.matchReason;
        matchesByTag[resolved.name] = existing.copyWith(
          score: boosted,
          matchReason: nextReason,
          description: existing.description ?? description,
          isWikiMatch: existing.isWikiMatch || isWiki,
        );
      }
    }

    // 1. Direct exact / joined phrase check (e.g. "blue eyes" -> "blue_eyes").
    if (hasDb) {
      final joinedWhole = normalizedSentence.contains(' ')
          ? normalizedSentence.replaceAll(' ', '_')
          : normalizedSentence;
      final exact = _resolveLocalTagCached(joinedWhole);
      if (exact != null) {
        recordCandidate(
          exact.name,
          preResolved: exact,
          score: 120,
          reason: exact.antecedentName != null
              ? 'Alias: ${exact.antecedentName}'
              : 'Exact tag match',
        );
      }
    }

    // 2. Tokenize once; match multi-word plain-English phrases via pre-indexed
    //    first-word buckets (O(words) with zero RegExp allocations).
    final rawWords = normalizedSentence.split(' ');
    if (rawWords.length >= 2) {
      Set<int>? matchedPhraseRanks;
      for (var i = 0; i < rawWords.length - 1; i++) {
        final candidates = SemanticTagDictionary._phrasesStartingWith(
          rawWords[i],
        );
        if (candidates == null) continue;
        for (final phrase in candidates) {
          if (matchedPhraseRanks != null &&
              matchedPhraseRanks.contains(phrase.rank)) {
            continue;
          }
          if (_matchesWordsAt(rawWords, i, phrase.words)) {
            (matchedPhraseRanks ??= <int>{}).add(phrase.rank);
            for (var j = 0; j < phrase.tags.length; j++) {
              recordCandidate(
                phrase.tags[j],
                score: 105 - (j * 6),
                reason: 'Matches "${phrase.phrase}"',
              );
            }
          }
        }
      }
    }

    // 3. Synthesize adjacent adjective+noun compounds.
    for (var i = 0; i < rawWords.length - 1; i++) {
      final left = rawWords[i] == 'gray' ? 'grey' : rawWords[i];
      final right = rawWords[i + 1];
      final pair = '${left}_$right';
      if (hasDb) {
        final pairHit = _resolveLocalTagCached(pair);
        if (pairHit != null) {
          recordCandidate(
            pairHit.name,
            preResolved: pairHit,
            score: 112,
            reason: 'Compound "${rawWords[i]} $right"',
          );
        }
      } else if (SemanticTagDictionary.compoundAdjectives.contains(left) &&
          SemanticTagDictionary.compoundNouns.contains(right)) {
        recordCandidate(
          pair,
          score: 108,
          reason: 'Compound "${rawWords[i]} $right"',
        );
      }
    }

    // 4. Meaningful keyword expansion + local SQLite prefix & word-boundary scan.
    final keywords = <String>[
      for (final w in rawWords)
        if (!SemanticTagDictionary.isStopWord(w) && w.length >= 2) w,
    ];
    final effectiveKeywords = keywords.isNotEmpty ? keywords : rawWords;
    var wordBoundaryScans = 0;

    for (final word in effectiveKeywords.take(8)) {
      final variants = SemanticTagDictionary.stemVariants(word);

      // Dictionary concept lookup
      var matchedConcept = false;
      for (final variant in variants) {
        final mapped = SemanticTagDictionary.wordMap[variant];
        if (mapped != null) {
          matchedConcept = true;
          for (var i = 0; i < mapped.length; i++) {
            recordCandidate(
              mapped[i],
              score: 92 - (i * 5),
              reason: 'Matches "$word"',
            );
          }
        }
      }

      // Direct prefix concept match (e.g. typing "hood" finds "hoodie")
      if (!matchedConcept && word.length >= 3) {
        final bucket = SemanticTagDictionary._wordPrefixBucket(word);
        if (bucket != null) {
          var added = 0;
          for (final entry in bucket) {
            if (entry.key.startsWith(word)) {
              for (final tag in entry.value.take(2)) {
                recordCandidate(
                  tag,
                  score: 72,
                  reason: 'Concept "${entry.key}"',
                );
                added++;
              }
              if (added >= 6) break;
            }
          }
        }
      }

      if (hasDb) {
        // Direct DB exact/alias resolution for each stem variant
        for (final variant in variants) {
          final hit = _resolveLocalTagCached(variant);
          if (hit != null) {
            recordCandidate(
              hit.name,
              preResolved: hit,
              score: variant == word ? 100 : 94,
              reason: hit.antecedentName != null
                  ? 'Alias: ${hit.antecedentName}'
                  : 'Matches "$word"',
            );
          }
        }

        // Prefix matches (e.g. "blush" -> "blush", "blushing")
        final prefixHits = _searchPrefixCached(word, limit: 8);
        for (var i = 0; i < prefixHits.length; i++) {
          final hit = prefixHits[i];
          recordCandidate(
            hit.name,
            preResolved: hit,
            score: 82 - (i * 2),
            reason: hit.antecedentName != null
                ? 'Alias: ${hit.antecedentName}'
                : 'Starts with "$word"',
          );
        }

        // Compound / word-boundary matches (e.g. "eyes" -> "blue_eyes", "glowing_eyes").
        // Guarded against 1-2 char tokens and capped per query so full-table
        // SQLite LIKE scans never stall interactive typing.
        if (includeWordBoundaryDbScan &&
            word.length >= 3 &&
            wordBoundaryScans < _maxWordBoundaryScansPerQuery) {
          wordBoundaryScans++;
          final wordHits = _searchWordMatchesCached(
            word,
            category: categoryFilter,
            limit: 10,
          );
          for (var i = 0; i < wordHits.length; i++) {
            final hit = wordHits[i];
            recordCandidate(
              hit.name,
              preResolved: hit,
              score: 76 - (i * 1.5),
              reason: 'Contains "$word"',
            );
          }
        }
      }
    }

    final ranked = List<SemanticTagMatch>.unmodifiable(
      _rankMatches(matchesByTag.values, limit: limit),
    );
    _localSearchCache.put(cacheKey, ranked);
    return ranked;
  }

  /// Translates a plain-English sentence (such as `"fluffy fox in woods"` or
  /// `"red panda looking at camera rating:s"`) into a concise, directly
  /// searchable list of e621 tags while preserving explicit metatags (`:`) and
  /// `-exclude`/`~or` tokens.
  SemanticQueryTranslation translatePhraseToQuery(
    String rawInput, {
    int suggestionLimit = 10,
  }) {
    final trimmed = rawInput.trim();
    if (trimmed.isEmpty) {
      return const SemanticQueryTranslation(tags: [], suggestions: []);
    }

    final hasDb = _syncCacheWithDatabase();
    final cacheKey = _translationCacheKey(trimmed, suggestionLimit);
    final cached = _translationCache.get(cacheKey);
    if (cached != null) return cached;

    String resolveCanonical(String candidate) {
      if (hasDb) {
        final hit = _resolveLocalTagCached(candidate);
        if (hit != null) return hit.name;
      }
      return _normalizeTagCandidate(candidate);
    }

    final explicitTokens = <String>[];
    final plainParts = <String>[];
    for (final token in trimmed.split(_whitespaceRegex)) {
      if (token.isEmpty) continue;
      if (token.contains(':') ||
          token == '(' ||
          token == ')' ||
          (token.length > 1 &&
              (token.startsWith('-') || token.startsWith('~')))) {
        explicitTokens.add(token);
      } else {
        plainParts.add(token);
      }
    }

    final translatedTags = <String>[];
    final seenLower = <String>{};

    void addTag(String tag) {
      final clean = tag.trim();
      if (clean.isEmpty) return;
      final lower = clean.toLowerCase();
      if (seenLower.add(lower)) {
        translatedTags.add(clean);
      }
    }

    final plainNormalized = plainParts.isEmpty
        ? ''
        : _normalizeSentence(plainParts.join(' '));

    if (plainNormalized.isNotEmpty) {
      final words = plainNormalized.split(' ').toList();

      // 1. Match longest known multi-word phrases first and consume them
      //    using the pre-indexed first-word lookup table (zero RegExp work).
      if (words.length >= 2) {
        List<_IndexedPhrase>? candidates;
        Set<int>? seenRanks;
        for (var i = 0; i < words.length - 1; i++) {
          final bucket = SemanticTagDictionary._phrasesStartingWith(words[i]);
          if (bucket == null) continue;
          for (final phrase in bucket) {
            if (i + phrase.words.length <= words.length) {
              seenRanks ??= <int>{};
              if (seenRanks.add(phrase.rank)) {
                (candidates ??= <_IndexedPhrase>[]).add(phrase);
              }
            }
          }
        }
        if (candidates != null) {
          if (candidates.length > 1) {
            candidates.sort((a, b) => a.rank.compareTo(b.rank));
          }
          for (final phrase in candidates) {
            if (words.length < phrase.words.length) continue;
            if (_consumePhraseWords(words, phrase.words)) {
              if (phrase.tags.isNotEmpty) {
                addTag(resolveCanonical(phrase.tags.first));
              }
              if (words.isEmpty) break;
            }
          }
        }
      }

      // 2. Match remaining adjacent compounds (e.g. "blue eyes" -> "blue_eyes")
      //    and individual non-stop words.
      var i = 0;
      while (i < words.length) {
        if (i + 1 < words.length) {
          final left = words[i] == 'gray' ? 'grey' : words[i];
          final right = words[i + 1];
          final pair = '${left}_$right';
          if (hasDb) {
            final pairHit = _resolveLocalTagCached(pair);
            if (pairHit != null) {
              addTag(pairHit.name);
              i += 2;
              continue;
            }
          } else if (SemanticTagDictionary.compoundAdjectives.contains(left) &&
              SemanticTagDictionary.compoundNouns.contains(right)) {
            addTag(pair);
            i += 2;
            continue;
          }
        }

        final word = words[i];
        i++;
        if (SemanticTagDictionary.isStopWord(word) || word.length < 2) {
          continue;
        }

        String? chosen;
        final variants = SemanticTagDictionary.stemVariants(word);
        for (final variant in variants) {
          final mapped = SemanticTagDictionary.wordMap[variant];
          if (mapped != null && mapped.isNotEmpty) {
            chosen = resolveCanonical(mapped.first);
            break;
          }
        }
        if (chosen == null && hasDb) {
          for (final variant in variants) {
            final hit = _resolveLocalTagCached(variant);
            if (hit != null) {
              chosen = hit.name;
              break;
            }
          }
        }
        addTag(chosen ?? word);
      }
    }

    for (final explicit in explicitTokens) {
      addTag(explicit);
    }

    // Use indexed dictionary + B-tree prefix lookups only (no full-table LIKE
    // scans) so live keystroke translation stays sub-millisecond even on huge
    // local SQLite tag databases.
    final suggestions = plainNormalized.isEmpty || suggestionLimit <= 0
        ? const <SemanticTagMatch>[]
        : _searchLocalNormalized(
            plainNormalized,
            hasDb: hasDb,
            limit: suggestionLimit + translatedTags.length,
            includeWordBoundaryDbScan: false,
          )
              .where((m) => !seenLower.contains(m.tag.name.toLowerCase()))
              .take(suggestionLimit)
              .toList(growable: false);

    final result = SemanticQueryTranslation(
      tags: List.unmodifiable(translatedTags),
      suggestions: List.unmodifiable(suggestions),
    );
    _translationCache.put(cacheKey, result);
    return result;
  }

  /// Online semantic tag discovery backed by e621's own Wiki definition search
  /// (`GET /wiki_pages.json?search[body_matches]=...`) and server-side trigram
  /// fuzzy matching (`GET /tags.json?search[fuzzy_name_matches]=...`).
  Future<List<SemanticTagMatch>> searchOnline({
    required SiteAccount account,
    required String rawQuery,
    int? categoryFilter,
    int limit = 20,
    CancelToken? cancelToken,
  }) async {
    final clean = rawQuery.trim();
    if (clean.length < 2) return const [];

    final hasDb = _syncCacheWithDatabase();
    final matchesByTag = <String, SemanticTagMatch>{};

    // Query wiki descriptions and (for concise queries) fuzzy tag names in parallel.
    final normalized = _normalizeSentence(clean);
    final words = normalized.isEmpty ? const <String>[] : normalized.split(' ');
    final shouldRunFuzzy = words.length <= 3;

    List<WikiPageSummary> wikiPages = const [];
    List<TagSuggestion> fuzzyTags = const [];

    await Future.wait([
      () async {
        try {
          wikiPages = await apiClient.searchWikiPagesByMeaning(
            account: account,
            query: clean,
            limit: limit,
            cancelToken: cancelToken,
          );
        } catch (_) {
          // Graceful fallback if offline or rate-limited.
        }
      }(),
      if (shouldRunFuzzy)
        () async {
          try {
            fuzzyTags = await apiClient.searchTagsFuzzy(
              account: account,
              query: clean.replaceAll(' ', '_'),
              category: categoryFilter,
              limit: 12,
              cancelToken: cancelToken,
            );
          } catch (_) {}
        }(),
    ]);

    for (var i = 0; i < wikiPages.length; i++) {
      final page = wikiPages[i];
      final title = page.title.trim().toLowerCase();
      // Skip non-tag site help / meta wiki articles (e.g. e621:tags, howto:...).
      if (title.isEmpty ||
          title.startsWith('e621:') ||
          title.startsWith('howto:') ||
          title.startsWith('help:') ||
          title.startsWith('tag_group:') ||
          title.startsWith('list_of_')) {
        continue;
      }

      TagSuggestion? resolved;
      if (hasDb) {
        resolved = _resolveLocalTagCached(title);
      }
      resolved ??= TagSuggestion(
        id: 0,
        name: title,
        category: _categoryIdFromName(page.categoryName),
        postCount: 0,
      );

      if (categoryFilter != null && resolved.category != categoryFilter) {
        continue;
      }

      final excerpt = page.plainExcerpt;
      matchesByTag[resolved.name] = SemanticTagMatch(
        tag: resolved,
        score: 88 - (i * 1.5),
        matchReason: 'e621 Wiki match',
        description: excerpt.isNotEmpty ? excerpt : null,
        isWikiMatch: true,
      );
    }

    for (var i = 0; i < fuzzyTags.length; i++) {
      final tag = fuzzyTags[i];
      if (categoryFilter != null && tag.category != categoryFilter) continue;
      final existing = matchesByTag[tag.name];
      if (existing == null) {
        matchesByTag[tag.name] = SemanticTagMatch(
          tag: tag,
          score: 80 - (i * 2),
          matchReason: 'Similar spelling',
        );
      } else {
        matchesByTag[tag.name] = existing.copyWith(
          tag: existing.tag.postCount == 0 ? tag : existing.tag,
          score: existing.score + 12,
        );
      }
    }

    return _rankMatches(matchesByTag.values, limit: limit);
  }

  /// Merges local instant matches and online e621 Wiki / fuzzy matches cleanly.
  static List<SemanticTagMatch> mergeResults({
    required List<SemanticTagMatch> local,
    required List<SemanticTagMatch> online,
    int limit = 35,
  }) {
    final merged = <String, SemanticTagMatch>{};
    for (final item in local) {
      merged[item.tag.name] = item;
    }
    for (final item in online) {
      final existing = merged[item.tag.name];
      if (existing == null) {
        merged[item.tag.name] = item;
      } else {
        merged[item.tag.name] = existing.copyWith(
          tag: existing.tag.postCount > 0 ? existing.tag : item.tag,
          score: existing.score + 18,
          description: item.description ?? existing.description,
          isWikiMatch: existing.isWikiMatch || item.isWikiMatch,
        );
      }
    }
    return _rankMatches(merged.values, limit: limit);
  }

  static List<SemanticTagMatch> _rankMatches(
    Iterable<SemanticTagMatch> items, {
    required int limit,
  }) {
    // Precompute log-scaled popularity scores once per item (O(N)) rather than
    // recomputing math.log on every comparator invocation (O(N log N)).
    final scored = [
      for (final item in items)
        (
          match: item,
          totalScore:
              item.score +
              (item.tag.postCount > 0
                  ? math.log(item.tag.postCount + 1) * 3.2
                  : 0.0),
        ),
    ]..sort((a, b) {
        final totalCmp = b.totalScore.compareTo(a.totalScore);
        if (totalCmp != 0) return totalCmp;
        return b.match.tag.postCount.compareTo(a.match.tag.postCount);
      });
    final count = scored.length > limit ? limit : scored.length;
    return [for (var i = 0; i < count; i++) scored[i].match];
  }

  static String _translationCacheKey(String trimmed, int suggestionLimit) {
    final collapsed = trimmed.replaceAll(_whitespaceRegex, ' ');
    final hasCaseSensitiveSyntax =
        collapsed.contains(':') ||
        collapsed.contains('-') ||
        collapsed.contains('~');
    final normalizedKey = hasCaseSensitiveSyntax
        ? collapsed
        : collapsed.toLowerCase();
    return '$suggestionLimit|$normalizedKey';
  }

  static String _normalizeSentence(String raw) {
    final lower = raw.trim().toLowerCase();
    if (lower.isEmpty) return '';
    return lower.replaceAll(_sentenceNoiseRegex, ' ').trim();
  }

  static String _normalizeTagCandidate(String raw) {
    var text = raw.trim().toLowerCase();
    if (text.isEmpty) return '';
    text = text.replaceAll(_tagEdgePunctRegex, '');
    if (text.contains(_whitespaceRegex)) {
      text = text.replaceAll(_whitespaceRegex, '_');
    }
    if (text.contains('__')) {
      text = text.replaceAll(_multiUnderscoreRegex, '_');
    }
    if (text.startsWith('_') || text.endsWith('_')) {
      text = text.replaceAll(_edgeUnderscoreRegex, '');
    }
    return text;
  }

  static bool _matchesWordsAt(
    List<String> haystack,
    int start,
    List<String> needle,
  ) {
    final len = needle.length;
    if (start + len > haystack.length) return false;
    for (var k = 1; k < len; k++) {
      if (haystack[start + k] != needle[k]) return false;
    }
    return true;
  }

  static bool _consumePhraseWords(
    List<String> words,
    List<String> phraseWords,
  ) {
    final pLen = phraseWords.length;
    if (pLen == 0 || words.length < pLen) return false;
    var matched = false;
    var i = 0;
    while (i <= words.length - pLen) {
      var ok = true;
      for (var k = 0; k < pLen; k++) {
        if (words[i + k] != phraseWords[k]) {
          ok = false;
          break;
        }
      }
      if (ok) {
        matched = true;
        words.removeRange(i, i + pLen);
      } else {
        i++;
      }
    }
    return matched;
  }

  static int _categoryIdFromName(String? name) {
    if (name == null) return 0;
    final parsedInt = int.tryParse(name.trim());
    if (parsedInt != null && parsedInt >= 0 && parsedInt <= 8) {
      return parsedInt;
    }
    return switch (name.toLowerCase()) {
      'artist' => 1,
      'contributor' => 2,
      'copyright' => 3,
      'character' => 4,
      'species' => 5,
      'invalid' => 6,
      'meta' => 7,
      'lore' => 8,
      _ => 0,
    };
  }
}
