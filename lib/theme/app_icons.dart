import 'package:flutter/widgets.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';

/// Centralized icon registry for Flash.Ink.
///
/// Maps semantic icon names across the app to Phosphor Icons (`Regular` for
/// default/outline states and `Fill` for active/filled states). Keeping every
/// icon behind a single registry ensures consistent stroke weight across
/// screens and allows swapping or tuning individual icons in one place.
class AppIcons {
  AppIcons._();

  // ---------------------------------------------------------------------------
  // Navigation & Directional
  // ---------------------------------------------------------------------------

  static const IconData home = PhosphorIconsRegular.house;
  static const IconData homeFilled = PhosphorIconsFill.house;
  static const IconData explore = PhosphorIconsRegular.compass;
  static const IconData exploreFilled = PhosphorIconsFill.compass;
  static const IconData exploreOff = PhosphorIconsRegular.compassRose;
  static const IconData arrowBack = PhosphorIconsRegular.arrowLeft;
  static const IconData arrowForward = PhosphorIconsRegular.arrowRight;
  static const IconData chevronLeft = PhosphorIconsRegular.caretLeft;
  static const IconData chevronRight = PhosphorIconsRegular.caretRight;
  static const IconData arrowRight = PhosphorIconsRegular.caretRight;
  static const IconData chevronDown = PhosphorIconsRegular.caretDown;
  static const IconData chevronUp = PhosphorIconsRegular.caretUp;
  static const IconData openInNew = PhosphorIconsRegular.arrowSquareOut;
  static const IconData swapHoriz = PhosphorIconsRegular.arrowsLeftRight;
  static const IconData swapVert = PhosphorIconsRegular.arrowsDownUp;
  static const IconData syncAlt = PhosphorIconsRegular.arrowsClockwise;
  static const IconData unfoldMore = PhosphorIconsRegular.arrowsOutLineVertical;
  static const IconData unfoldLess = PhosphorIconsRegular.arrowsInLineVertical;
  static const IconData moreVert = PhosphorIconsRegular.dotsThreeVertical;
  static const IconData close = PhosphorIconsRegular.x;
  static const IconData add = PhosphorIconsRegular.plus;
  static const IconData addCircle = PhosphorIconsRegular.plusCircle;
  static const IconData removeCircle = PhosphorIconsRegular.minusCircle;
  static const IconData refresh = PhosphorIconsRegular.arrowClockwise;
  static const IconData autorenew = PhosphorIconsRegular.arrowsClockwise;
  static const IconData repeat = PhosphorIconsRegular.repeat;
  static const IconData apps = PhosphorIconsRegular.squaresFour;
  static const IconData viewStream = PhosphorIconsRegular.rows;
  static const IconData viewStreamFilled = PhosphorIconsFill.rows;

  // ---------------------------------------------------------------------------
  // Communication & Messaging
  // ---------------------------------------------------------------------------

  static const IconData chat = PhosphorIconsRegular.chatCircle;
  static const IconData chatFilled = PhosphorIconsFill.chatCircle;
  static const IconData chatRead = PhosphorIconsRegular.chatCircleDots;
  static const IconData forum = PhosphorIconsRegular.chatsCircle;
  static const IconData sms = PhosphorIconsRegular.chatText;
  static const IconData smsFailed = PhosphorIconsRegular.chatCenteredText;
  static const IconData email = PhosphorIconsRegular.envelope;
  static const IconData emailRead = PhosphorIconsRegular.envelopeOpen;
  static const IconData emailUnread = PhosphorIconsRegular.envelopeSimple;
  static const IconData alternateEmail = PhosphorIconsRegular.at;
  static const IconData send = PhosphorIconsRegular.paperPlaneTilt;
  static const IconData phone = PhosphorIconsRegular.phone;
  static const IconData phoneInTalk = PhosphorIconsRegular.phoneCall;
  static const IconData phoneMobile = PhosphorIconsRegular.deviceMobile;
  static const IconData phoneSetup = PhosphorIconsRegular.deviceMobileCamera;
  static const IconData phoneLock = PhosphorIconsRegular.lockKey;
  static const IconData notifications = PhosphorIconsRegular.bell;
  static const IconData notificationsFilled = PhosphorIconsFill.bell;
  static const IconData notificationsActive = PhosphorIconsRegular.bellRinging;
  static const IconData volumeOff = PhosphorIconsRegular.speakerSlash;
  static const IconData supportAgent = PhosphorIconsRegular.headset;

  // ---------------------------------------------------------------------------
  // Users, Studios & Social
  // ---------------------------------------------------------------------------

  static const IconData person = PhosphorIconsRegular.user;
  static const IconData personFilled = PhosphorIconsFill.user;
  static const IconData personAdd = PhosphorIconsRegular.userPlus;
  static const IconData personSearch = PhosphorIconsRegular.userFocus;
  static const IconData people = PhosphorIconsRegular.users;
  static const IconData groups = PhosphorIconsRegular.usersThree;
  static const IconData storefront = PhosphorIconsRegular.storefront;
  static const IconData storefrontFilled = PhosphorIconsFill.storefront;
  static const IconData share = PhosphorIconsRegular.shareNetwork;
  static const IconData iosShare = PhosphorIconsRegular.export;
  static const IconData link = PhosphorIconsRegular.link;
  static const IconData copy = PhosphorIconsRegular.copy;
  static const IconData qrCode = PhosphorIconsRegular.qrCode;
  static const IconData publicGlobe = PhosphorIconsRegular.globe;
  static const IconData language = PhosphorIconsRegular.translate;
  static const IconData devices = PhosphorIconsRegular.devices;
  static const IconData bodyPlacement = PhosphorIconsRegular.personArmsSpread;

  // ---------------------------------------------------------------------------
  // Discovery, Search & Location
  // ---------------------------------------------------------------------------

  static const IconData search = PhosphorIconsRegular.magnifyingGlass;
  static const IconData searchOff = PhosphorIconsRegular.magnifyingGlassMinus;
  static const IconData filter = PhosphorIconsRegular.slidersHorizontal;
  static const IconData location = PhosphorIconsRegular.mapPin;
  static const IconData locationFilled = PhosphorIconsFill.mapPin;
  static const IconData map = PhosphorIconsRegular.mapTrifold;
  static const IconData editLocation = PhosphorIconsRegular.mapPinPlus;
  static const IconData myLocation = PhosphorIconsRegular.crosshair;
  static const IconData navigation = PhosphorIconsRegular.navigationArrow;
  static const IconData nearMe = PhosphorIconsRegular.paperPlaneRight;
  static const IconData directions = PhosphorIconsRegular.mapPinLine;
  static const IconData pin = PhosphorIconsRegular.pushPin;

  // ---------------------------------------------------------------------------
  // Booking, Calendar & Time
  // ---------------------------------------------------------------------------

  static const IconData calendar = PhosphorIconsRegular.calendarBlank;
  static const IconData calendarFilled = PhosphorIconsFill.calendarBlank;
  static const IconData calendarMonth = PhosphorIconsRegular.calendar;
  static const IconData dateRange = PhosphorIconsRegular.calendarDots;
  static const IconData editCalendar = PhosphorIconsRegular.calendarPlus;
  static const IconData eventAvailable = PhosphorIconsRegular.calendarCheck;
  static const IconData eventAvailableFilled = PhosphorIconsFill.calendarCheck;
  static const IconData eventBusy = PhosphorIconsRegular.calendarX;
  static const IconData eventNote = PhosphorIconsRegular.calendarDots;
  static const IconData eventRepeat = PhosphorIconsRegular.repeat;
  static const IconData clock = PhosphorIconsRegular.clock;
  static const IconData clockFilled = PhosphorIconsFill.clock;
  static const IconData timer = PhosphorIconsRegular.timer;
  static const IconData hourglass = PhosphorIconsRegular.hourglassHigh;
  static const IconData history = PhosphorIconsRegular.clockCounterClockwise;
  static const IconData lockClock = PhosphorIconsRegular.clockCountdown;
  static const IconData vacation = PhosphorIconsRegular.umbrella;
  static const IconData vacationFilled = PhosphorIconsFill.umbrella;
  static const IconData nightsStay = PhosphorIconsRegular.moonStars;
  static const IconData infinity = PhosphorIconsRegular.infinity;

  // ---------------------------------------------------------------------------
  // Favorites, Bookmarks & Ratings
  // ---------------------------------------------------------------------------

  static const IconData favorite = PhosphorIconsRegular.heart;
  static const IconData favoriteFilled = PhosphorIconsFill.heart;
  static const IconData bookmark = PhosphorIconsRegular.bookmarkSimple;
  static const IconData bookmarkFilled = PhosphorIconsFill.bookmarkSimple;
  static const IconData star = PhosphorIconsRegular.star;
  static const IconData starFilled = PhosphorIconsFill.star;
  static const IconData stars = PhosphorIconsFill.starFour;
  static const IconData sparkle = PhosphorIconsRegular.sparkle;
  static const IconData sparkleFilled = PhosphorIconsFill.sparkle;
  static const IconData flash = PhosphorIconsRegular.lightning;
  static const IconData flashFilled = PhosphorIconsFill.lightning;

  // ---------------------------------------------------------------------------
  // Trust, Security & Status
  // ---------------------------------------------------------------------------

  static const IconData verified = PhosphorIconsFill.sealCheck;
  static const IconData verifiedUser = PhosphorIconsRegular.shieldCheck;
  static const IconData shield = PhosphorIconsRegular.shield;
  static const IconData policy = PhosphorIconsRegular.scales;
  static const IconData privacyTip = PhosphorIconsRegular.shieldWarning;
  static const IconData gavel = PhosphorIconsRegular.gavel;
  static const IconData lock = PhosphorIconsRegular.lock;
  static const IconData fingerprint = PhosphorIconsRegular.fingerprint;
  static const IconData check = PhosphorIconsRegular.check;
  static const IconData checkCircle = PhosphorIconsRegular.checkCircle;
  static const IconData checkCircleFilled = PhosphorIconsFill.checkCircle;
  static const IconData doneAll = PhosphorIconsRegular.checks;
  static const IconData error = PhosphorIconsRegular.warningCircle;
  static const IconData warning = PhosphorIconsRegular.warning;
  static const IconData info = PhosphorIconsRegular.info;
  static const IconData help = PhosphorIconsRegular.question;
  static const IconData block = PhosphorIconsRegular.prohibit;
  static const IconData visibility = PhosphorIconsRegular.eye;
  static const IconData visibilityOff = PhosphorIconsRegular.eyeSlash;
  static const IconData radioChecked = PhosphorIconsFill.radioButton;
  static const IconData radioUnchecked = PhosphorIconsRegular.circle;
  static const IconData circleFilled = PhosphorIconsFill.circle;
  static const IconData wifiOff = PhosphorIconsRegular.wifiSlash;
  static const IconData networkCheck = PhosphorIconsRegular.wifiHigh;
  static const IconData keyboardHide = PhosphorIconsRegular.keyboard;
  static const IconData logout = PhosphorIconsRegular.signOut;
  static const IconData settings = PhosphorIconsRegular.gear;

  // ---------------------------------------------------------------------------
  // Tattoo, Media & Craft
  // ---------------------------------------------------------------------------

  static const IconData brush = PhosphorIconsRegular.paintBrush;
  static const IconData brushFilled = PhosphorIconsFill.paintBrush;
  static const IconData draw = PhosphorIconsRegular.pencilSimpleLine;
  static const IconData palette = PhosphorIconsRegular.palette;
  static const IconData anchor = PhosphorIconsRegular.anchor;
  static const IconData gesture = PhosphorIconsRegular.scribbleLoop;
  static const IconData water = PhosphorIconsRegular.waves;
  static const IconData contrast = PhosphorIconsRegular.circleHalf;
  static const IconData straighten = PhosphorIconsRegular.ruler;
  static const IconData healing = PhosphorIconsRegular.bandaids;
  static const IconData healthSafety = PhosphorIconsRegular.firstAidKit;
  static const IconData camera = PhosphorIconsRegular.camera;
  static const IconData cameraFilled = PhosphorIconsFill.camera;
  static const IconData addPhoto = PhosphorIconsRegular.imageSquare;
  static const IconData image = PhosphorIconsRegular.image;
  static const IconData photoLibrary = PhosphorIconsRegular.images;
  static const IconData photoLibraryFilled = PhosphorIconsFill.images;
  static const IconData brokenImage = PhosphorIconsRegular.imageBroken;
  static const IconData crop = PhosphorIconsRegular.crop;
  static const IconData attachFile = PhosphorIconsRegular.paperclip;
  static const IconData fileUpload = PhosphorIconsRegular.uploadSimple;
  static const IconData document = PhosphorIconsRegular.fileText;
  static const IconData article = PhosphorIconsRegular.article;
  static const IconData note = PhosphorIconsRegular.note;
  static const IconData notes = PhosphorIconsRegular.notepad;
  static const IconData book = PhosphorIconsRegular.bookOpen;
  static const IconData bookFilled = PhosphorIconsFill.bookOpen;
  static const IconData checklist = PhosphorIconsRegular.listChecks;
  static const IconData edit = PhosphorIconsRegular.pencilSimple;
  static const IconData editNote = PhosphorIconsRegular.notePencil;
  static const IconData delete = PhosphorIconsRegular.trash;
  static const IconData archive = PhosphorIconsRegular.archive;
  static const IconData handStop = PhosphorIconsRegular.handPalm;

  // ---------------------------------------------------------------------------
  // Payments & Commerce
  // ---------------------------------------------------------------------------

  static const IconData payments = PhosphorIconsRegular.money;
  static const IconData creditCard = PhosphorIconsRegular.creditCard;
  static const IconData accountBalance = PhosphorIconsRegular.bank;
  static const IconData attachMoney = PhosphorIconsRegular.currencyDollar;
  static const IconData currencyExchange = PhosphorIconsRegular.coins;
  static const IconData receipt = PhosphorIconsRegular.receipt;
  static const IconData receiptFilled = PhosphorIconsFill.receipt;
  static const IconData giftCard = PhosphorIconsRegular.gift;
  static const IconData giftCardFilled = PhosphorIconsFill.gift;

  // ---------------------------------------------------------------------------
  // Brand & Auth Providers
  // ---------------------------------------------------------------------------

  static const IconData apple = PhosphorIconsFill.appleLogo;
  static const IconData google = PhosphorIconsFill.googleLogo;
}
