import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

abstract interface class LocaleStore {
  Future<String?> load();
  Future<void> save(String language);
}

final class EmptyLocaleStore implements LocaleStore {
  const EmptyLocaleStore();
  @override
  Future<String?> load() async => null;
  @override
  Future<void> save(String language) async {}
}

final class PreferencesLocaleStore implements LocaleStore {
  PreferencesLocaleStore({SharedPreferencesAsync? preferences})
    : _preferences = preferences ?? SharedPreferencesAsync();
  final SharedPreferencesAsync _preferences;
  static const key = 'manisa_locale_v1';
  @override
  Future<String?> load() => _preferences.getString(key);
  @override
  Future<void> save(String language) => _preferences.setString(key, language);
}

final class ManisaLocaleController extends ValueNotifier<String> {
  ManisaLocaleController(this.store) : super('fa');
  final LocaleStore store;
  int _revision = 0;
  bool _disposed = false;
  Future<void> _tail = Future.value();
  Future<void> restore() async {
    final revision = _revision;
    try {
      final code = await store.load();
      if (!_disposed && revision == _revision && supported.contains(code))
        value = code!;
    } catch (_) {
      /* First launch remains usable in Persian. */
    }
  }

  static const supported = {'fa', 'en', 'ar'};
  Future<void> select(String code) {
    if (!supported.contains(code)) throw ArgumentError.value(code);
    final revision = ++_revision;
    final task = _tail.then((_) async {
      await store.save(code);
      if (!_disposed && revision == _revision) value = code;
    });
    _tail = task.catchError((Object _) {});
    return task;
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

class ManisaLocaleScope extends InheritedWidget {
  const ManisaLocaleScope({
    required this.controller,
    required super.child,
    super.key,
  });
  final ManisaLocaleController controller;
  static ManisaLocaleController? of(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<ManisaLocaleScope>()
      ?.controller;
  @override
  bool updateShouldNotify(ManisaLocaleScope oldWidget) =>
      controller != oldWidget.controller;
}

final class ManisaCopy {
  const ManisaCopy(this.language);
  final String language;
  static ManisaCopy of(BuildContext context) => ManisaCopy(
    ManisaLocaleScope.of(context) == null
        ? 'fa'
        : Localizations.maybeLocaleOf(context)?.languageCode ?? 'fa',
  );
  String number(Object value) {
    var s = value.toString();
    for (var i = 0; i < 10; i++) {
      s = s.replaceAll('۰۱۲۳۴۵۶۷۸۹'[i], '$i').replaceAll('٠١٢٣٤٥٦٧٨٩'[i], '$i');
    }
    s = s.replaceAll('٫', '.').replaceAll('٪', '%');
    if (language == 'en') return s;
    final digits = language == 'fa' ? '۰۱۲۳۴۵۶۷۸۹' : '٠١٢٣٤٥٦٧٨٩';
    return s
        .replaceAllMapped(RegExp('[0-9]'), (m) => digits[int.parse(m[0]!)])
        .replaceAll('.', '٫')
        .replaceAll('%', '٪');
  }

  String text(String source) {
    if (language == 'fa') return source;
    final entry = translations[source];
    if (entry != null) return entry[language == 'en' ? 0 : 1];
    final generated = _generated(source);
    if (generated != null) return generated;
    for (final template in templates) {
      final match = template.$1.firstMatch(source);
      if (match != null)
        return template.$2[language == 'en' ? 0 : 1].replaceAllMapped(
          RegExp(r'\{(\d+)\}'),
          (m) => number(match.group(int.parse(m[1]!))!),
        );
    }
    if (RegExp(r'^[0-9۰-۹٠-٩+%٪°CVAWkWh.٫−—:/ \-]+$').hasMatch(source))
      return number(source);
    // Identifiers, user-assigned names and raw support diagnostics are not translated.
    return source;
  }

  String? _generated(String source) {
    final en = language == 'en';
    final total = RegExp(r'^([۰-۹0-9]+) (دستگاه|وسیله|اتاق|خروجی)$')
        .firstMatch(source);
    if (total != null) {
      final digits = number(total[1]!);
      final singular = RegExp(r'^[۰0]*[۱1]$').hasMatch(total[1]!);
      final (noun, plural, arabicLabel) = switch (total[2]!) {
        'اتاق' => ('room', 'rooms', 'الغرف'),
        'خروجی' => ('output', 'outputs', 'المخارج'),
        _ => ('device', 'devices', 'الأجهزة'),
      };
      return en
          ? '$digits ${singular ? noun : plural}'
          : '$arabicLabel: $digits';
    }
    final room = RegExp(
      r'^اتاق «(.+)» حذف شود؟(?: ([۰-۹0-9]+) دستگاه به بخش «بدون اتاق» منتقل می‌شود\.)?$',
    ).firstMatch(source);
    if (room != null) {
      final count = room.group(2);
      return en
          ? 'Delete room “${room[1]}”?${count == null ? '' : ' ${number(count)} devices will move to No room.'}'
          : 'حذف الغرفة «${room[1]}»؟${count == null ? '' : ' سيتم نقل ${number(count)} أجهزة إلى بلا غرفة.'}';
    }
    final summary = RegExp(
      r'^(آخرین وضعیت: )?([۰-۹0-9]+) از ([۰-۹0-9]+) خروجی روشن(?: · ([۰-۹0-9]+) نامشخص)?$',
    ).firstMatch(source);
    if (summary != null) {
      final prefix = summary[1] == null
          ? ''
          : en
          ? 'Last confirmed: '
          : 'آخر حالة مؤكدة: ';
      final on = number(summary[2]!);
      final total = number(summary[3]!);
      final unknown = summary[4];
      return '$prefix${en ? '$on of $total outputs on' : '$on من $total مخارج تعمل'}${unknown == null
          ? ''
          : en
          ? ' · ${number(unknown)} unknown'
          : ' · ${number(unknown)} غير معروف'}';
    }
    final time = RegExp(r'^([۰-۹0-9]{2}:[۰-۹0-9]{2}) · (.+)$')
        .firstMatch(source);
    if (time != null) {
      final days = time[2]!.split('، ');
      if (days.every((day) => translations.containsKey(day))) {
        return '${number(time[1]!)} · ${days.map(text).join(en ? ', ' : '، ')}';
      }
    }
    final metadata = RegExp(r'^([۰-۹0-9]+) خروجی · (.+)$').firstMatch(source);
    if (metadata != null)
      return '${number(metadata[1]!)} ${en ? 'outputs' : 'مخارج'} · ${metadata[2]}';
    final title = RegExp(r'^اتاق «(.+)»$').firstMatch(source);
    if (title != null) return en ? 'Room “${title[1]}”' : 'غرفة «${title[1]}»';
    final schedule = RegExp(
      r'^زمان‌بندی «(.+)» (اجرا و تایید شد\.|کامل تایید نشد\. وضعیت خروجی‌ها را بررسی کنید\.)$',
    ).firstMatch(source);
    if (schedule != null) {
      final confirmed = schedule[2]!.startsWith('اجرا');
      return en
          ? 'Schedule “${schedule[1]}” ${confirmed ? 'ran and was confirmed.' : 'was not fully confirmed. Check the outputs.'}'
          : 'الجدول «${schedule[1]}» ${confirmed ? 'تم تشغيله وتأكيده.' : 'لم يتم تأكيده بالكامل. تحقق من المخارج.'}';
    }
    return null;
  }

  static final templates = <(RegExp, List<String>)>[
    (
      RegExp(r'^مرحله ([۰-۹0-9]+) از ([۰-۹0-9]+)$'),
      ['Step {1} of {2}', 'الخطوة {1} من {2}'],
    ),
    (
      RegExp(r'^([۰-۹0-9]+) خروجی انتخاب شده$'),
      ['{1} outputs selected', 'تم اختيار {1} مخارج'],
    ),
    (RegExp(r'^سنسور ([۰-۹0-9]+)$'), ['Sensor {1}', 'المستشعر {1}']),
    (RegExp(r'^اندازه‌گیری ([۰-۹0-9]+)$'), ['Measurement {1}', 'القياس {1}']),
    (RegExp(r'^([۰-۹0-9]+) درصد$'), ['{1} percent', '{1} بالمئة']),
    (
      RegExp(r'^([۰-۹0-9]+) دستگاه در شبکه خانه در دسترس است\.$'),
      [
        '{1} devices available on your home network.',
        'عدد الأجهزة المتاحة على شبكة المنزل: {1}.',
      ],
    ),
    (RegExp(r'^آخرین بررسی: (.+)$'), ['Last checked: {1}', 'آخر تحقق: {1}']),
    (RegExp(r'^خروجی ([۰-۹0-9]+)$'), ['Output {1}', 'المخرج {1}']),
    (
      RegExp(r'^زمان باقی‌مانده: ([۰-۹0-9]+) ثانیه$'),
      ['Time left: {1} s', 'الوقت المتبقي: {1} ث'],
    ),
    (
      RegExp(r'^وضعیت ([۰-۹0-9]+) خروجی دریافت نشده$'),
      ['State of {1} outputs not received', 'لم تُستلم حالة {1} مخارج'],
    ),
    (
      RegExp(r'^([۰-۹0-9]+) از ([۰-۹0-9]+) خروجی روشن$'),
      ['{1} of {2} outputs on', '{1} من {2} مخارج تعمل'],
    ),
    (
      RegExp(r'^([۰-۹0-9]+) دستگاه در دسترس نیست$'),
      ['Unavailable devices: {1}', 'الأجهزة غير المتاحة: {1}'],
    ),
    (
      RegExp(r'^([۰-۹0-9]+) وسیله در شبکه خانه آماده است\.$'),
      [
        '{1} devices ready on your home network.',
        '{1} أجهزة جاهزة على شبكة المنزل.',
      ],
    ),
  ];
  static const translations = <String, List<String>>{
    "دستیار سناریو": ["Scene assistant", "مساعد المشاهد"],
    "ساخت سناریو با متن یا صدا به فارسی": [
      "Create scenes by typing or speaking in Persian",
      "أنشئ مشاهد بالكتابة أو التحدث بالفارسية",
    ],
    "سناریو را به فارسی بگویید یا بنویسید.": [
      "Describe your scene in Persian.",
      "صِف المشهد بالفارسية كتابةً أو صوتًا.",
    ],
    "درخواست سناریو": ["Scene request", "وصف المشهد"],
    "گفتن درخواست": ["Speak your request", "قل طلبك"],
    "در حال دریافت صدا…": ["Listening…", "جارٍ الاستماع…"],
    "اندروید صدا را به متن تبدیل می‌کند و ممکن است به اینترنت نیاز داشته باشد.":
        [
          "Android transcribes your voice and may need internet access.",
          "يحوّل أندرويد الصوت إلى نص وقد يحتاج إلى اتصال بالإنترنت.",
        ],
    "بررسی و آماده‌سازی": ["Prepare scene", "إعداد المشهد"],
    "بررسی سناریو": ["Review scene", "مراجعة المشهد"],
    "پیش از ذخیره، عملکرد دستگاه‌ها را بررسی کنید.": [
      "Review the device actions before saving.",
      "راجع إجراءات الأجهزة قبل الحفظ.",
    ],
    "برای ساخت سناریو، ابتدا یک دستگاه قابل‌کنترل اضافه کنید.": [
      "Add a controllable device to create a scene.",
      "أضف جهازًا يمكن التحكم فيه لإنشاء مشهد.",
    ],
    "صدا تشخیص داده نشد. دوباره بگویید یا متن را بنویسید.": [
      "No speech was recognized. Try again or type your request.",
      "تعذّر التعرّف على الكلام. حاول مجددًا أو اكتب طلبك.",
    ],
    "گفتاربه‌متن در دسترس نیست. درخواست را بنویسید.": [
      "Voice input is unavailable. Type your request.",
      "الإدخال الصوتي غير متاح. اكتب طلبك.",
    ],
    "نام دستگاه و کاری را که باید انجام دهد بنویسید. برای زمان اجرا از بخش زمان‌بندی‌ها استفاده کنید.":
        [
          "Enter the device name and action. To set a run time, use Schedules.",
          "أدخل اسم الجهاز والإجراء. لتحديد وقت التشغيل، استخدم الجداول.",
        ],
    "این نام را پیدا نکردیم. نام دستگاه یا خروجی را مثل صفحه خانه بنویسید.": [
      "We couldn’t find this name. Use the device or output name shown on Home.",
      "لم نعثر على هذا الاسم. استخدم الاسم الظاهر على الشاشة الرئيسية.",
    ],
    "چند خروجی با این نام پیدا شد. نام دستگاه یا اتاق را هم بنویسید.": [
      "More than one output has this name. Include the device or room name.",
      "هناك أكثر من مخرج بهذا الاسم. أضف اسم الجهاز أو الغرفة.",
    ],
    "این خروجی از رنگ یا شدت نور درخواستی پشتیبانی نمی‌کند.": [
      "This output does not support the requested color or brightness.",
      "لا يدعم هذا المخرج اللون أو السطوع المطلوب.",
    ],
    "برای یک خروجی دو تنظیم متفاوت نوشته‌اید. یکی را انتخاب کنید.": [
      "Two settings conflict on the same output. Choose one.",
      "هناك إعدادان متعارضان للمخرج نفسه. اختر أحدهما.",
    ],
    "شدت نور را از ۱ تا ۱۰۰ درصد وارد کنید. برای صفر درصد، از «خاموش» استفاده کنید.":
        [
          "Enter brightness from 1 to 100 percent. For zero, use “off”.",
          "أدخل سطوعًا بين ١ و١٠٠ بالمئة. للصفر، استخدم «إيقاف».",
        ],
    "نام سناریو باید ۱ تا ۶۰ نویسه باشد.": [
      "Use 1 to 60 characters for the scene name.",
      "استخدم من حرف واحد إلى ٦٠ حرفًا لاسم المشهد.",
    ],
    "هر سناریو تا ۳۲ خروجی دارد.": [
      "A scene can have up to 32 outputs.",
      "يمكن أن يتضمن المشهد ما يصل إلى ٣٢ مخرجًا.",
    ],
    "کد": ["Code", "الرمز"],
    "دستگاه فقط از فهرست این گوشی حذف می‌شود. برای اتصال دوباره ممکن است بازنشانی کارخانه لازم باشد.":
        [
          "The device will be removed from this phone only. Reconnecting may require a factory reset.",
          "سيُزال الجهاز من قائمة هذا الهاتف فقط. قد تتطلب إعادة توصيله إعادة ضبط المصنع.",
        ],
    "برای افزودن دوباره دستگاه، آن را در حالت اتصال قرار دهید.": [
      "To add the device again, put it in pairing mode.",
      "لإضافة الجهاز مجددًا، ضعه في وضع الاقتران.",
    ],
    "برق و باتری": ["Mains and battery", "الكهرباء والبطارية"],
    "باتری": ["Battery", "بطارية"],
    "تغذیه سیمی": ["Wired power", "طاقة سلكية"],
    "منبع تغذیه": ["Power source", "مصدر الطاقة"],
    "منبع": ["Source", "المصدر"],
    "فعال": ["Active", "نشط"],
    "آماده‌به‌کار": ["Standby", "وضع الاستعداد"],
    "نامشخص": ["Unknown", "غير معروف"],
    "شارژ باتری": ["Battery charge", "شحن البطارية"],
    "سطح باتری": ["Battery level", "مستوى البطارية"],
    "عادی": ["Normal", "عادي"],
    "کم": ["Low", "منخفض"],
    "بحرانی": ["Critical", "حرج"],
    "در حال شارژ": ["Charging", "قيد الشحن"],
    "شارژ کامل": ["Fully charged", "مشحونة بالكامل"],
    "در حال شارژ نیست": ["Not charging", "غير قيد الشحن"],
    "مشکلی پیش آمد. دوباره تلاش کنید.": [
      "Something went wrong. Try again.",
      "حدث خطأ. حاول مجددًا.",
    ],
    "به‌روزرسانی دستگاه": ["Device update", "تحديث الجهاز"],
    "به‌روزرسانی دستگاه‌ها": ["Device updates", "تحديثات الأجهزة"],
    "نسخه‌های جدید و تغییرات آن‌ها": [
      "New versions and release notes",
      "الإصدارات الجديدة وملاحظاتها",
    ],
    "هنوز دستگاهی اضافه نکرده‌اید.": [
      "You haven’t added a device yet.",
      "لم تضف أي جهاز بعد.",
    ],
    "به‌روزرسانی دستگاه در این نسخه از برنامه فعال نیست.": [
      "Device updates are unavailable in this version of Manisa.",
      "تحديثات الأجهزة غير متاحة في هذا الإصدار من مانيسا.",
    ],
    "به‌روزرسانی دستگاه در دسترس است": [
      "Device update available",
      "يتوفر تحديث للجهاز",
    ],
    "نسخه نصب‌شده": ["Installed version", "الإصدار المثبّت"],
    "نسخه جدید": ["New version", "الإصدار الجديد"],
    "تغییرات نسخه": ["Release notes", "ملاحظات الإصدار"],
    "به‌روزرسانی دستگاه شروع شود؟": [
      "Start the device update?",
      "هل تريد بدء تحديث الجهاز؟",
    ],
    "شروع به‌روزرسانی": ["Start update", "بدء التحديث"],
    "بررسی وضعیت نصب": ["Check installation status", "التحقق من حالة التثبيت"],
    "فعال‌کردن اعلان‌های به‌روزرسانی": [
      "Enable update notifications",
      "تفعيل إشعارات التحديث",
    ],
    "لغو ثبت برای دریافت به‌روزرسانی": [
      "Unregister from updates",
      "إلغاء التسجيل لتلقّي التحديثات",
    ],
    "ثبت دستگاه برای دریافت به‌روزرسانی": [
      "Register device for updates",
      "تسجيل الجهاز لتلقّي التحديثات",
    ],
    "کد ثبت دستگاه": ["Device enrollment code", "رمز تسجيل الجهاز"],
    "ثبت دستگاه": ["Enroll device", "تسجيل الجهاز"],
    "کد ثبت این دستگاه را از پشتیبانی مانیسا بگیرید.": [
      "Get this device’s registration code from Manisa support.",
      "اطلب رمز تسجيل هذا الجهاز من دعم مانيسا.",
    ],
    "کد ثبت معتبر نیست. آن را بررسی کنید و دوباره وارد کنید.": [
      "This registration code is invalid. Check it and enter it again.",
      "رمز التسجيل غير صالح. تحقّق منه وأدخله مجددًا.",
    ],
    "تنظیم اعلان‌ها باز نشد. اعلان‌های مانیسا را در تنظیمات گوشی بررسی کنید.": [
      "Couldn’t open notification settings. Check Manisa’s notifications in your phone settings.",
      "تعذّر فتح إعدادات الإشعارات. تحقّق من إشعارات مانيسا في إعدادات الهاتف.",
    ],
    "دستگاه را تا پایان نصب روشن نگه دارید. ممکن است هنگام راه‌اندازی دوباره، اتصال آن برای مدتی قطع شود.":
        [
          "Keep the device powered on until installation finishes. It may disconnect briefly while it restarts.",
          "أبقِ الجهاز قيد التشغيل حتى يكتمل التثبيت. قد ينقطع اتصاله مؤقتًا عند إعادة التشغيل.",
        ],
    "ارتباط با دستگاه یا سرویس به‌روزرسانی برقرار نشد.": [
      "Could not reach the device or the update service.",
      "تعذّر الاتصال بالجهاز أو بخدمة التحديث.",
    ],
    "کد ثبت با این مدل دستگاه سازگار نیست. کد مخصوص این دستگاه را بررسی کنید.":
        [
          "This registration code doesn’t match the device model. Check the code for this device.",
          "رمز التسجيل لا يطابق طراز الجهاز. تحقّق من الرمز المخصّص له.",
        ],
    "دستگاه برای دریافت به‌روزرسانی ثبت شد.": [
      "The device is enrolled for updates.",
      "تم تسجيل الجهاز لتلقي التحديثات.",
    ],
    "سازگاری این دستگاه با به‌روزرسانی تایید نشد.": [
      "Couldn’t confirm that this device supports the update.",
      "تعذّر التأكد من أن هذا الجهاز يدعم التحديث.",
    ],
    "نسخه جدید تغییر کرده است. پیش از نصب، تغییرات نسخه را دوباره بخوانید.": [
      "The available version has changed. Review the release notes again before installing.",
      "تغيّر الإصدار المتاح. راجع ملاحظات الإصدار مجددًا قبل التثبيت.",
    ],
    "دستگاه در حال نصب یا آماده‌سازی به‌روزرسانی دیگری است.": [
      "The device is already preparing or installing another update.",
      "يُحضّر الجهاز تحديثًا آخر أو يثبّته الآن.",
    ],
    "در انتظار تکمیل دریافت و نصب روی دستگاه…": [
      "Waiting for the device to finish downloading and installing…",
      "بانتظار اكتمال التنزيل والتثبيت على الجهاز…",
    ],
    "دستگاه درخواست به‌روزرسانی را نپذیرفت. اتصال دستگاه را بررسی کنید.": [
      "The device didn’t accept the update request. Check its connection.",
      "لم يقبل الجهاز طلب التحديث. تحقّق من اتصاله.",
    ],
    "نصب نسخه جدید روی دستگاه تایید شد.": [
      "The new version is installed.",
      "تأكّد تثبيت الإصدار الجديد على الجهاز.",
    ],
    "نسخه نصب‌شده با نسخه انتخاب‌شده مطابقت ندارد.": [
      "The installed version differs from the selected version.",
      "يختلف الإصدار المثبّت عن الإصدار المحدّد.",
    ],
    "نصب تایید نشد. وقتی دستگاه دوباره متصل شد، «بررسی نسخه جدید» را بزنید.": [
      "Couldn’t confirm installation. Once the device reconnects, select Check for updates.",
      "تعذّر تأكيد التثبيت. بعد عودة اتصال الجهاز، اختر «التحقق من التحديثات».",
    ],
    "این به‌روزرسانی سازگار نیست.": [
      "This update isn’t compatible.",
      "هذا التحديث غير متوافق.",
    ],
    "به‌روزرسانی برنامه": ["App update", "تحديث التطبيق"],
    "کد دسترسی آزمایشی": ["Pilot access code", "رمز الوصول التجريبي"],
    "ذخیره کد دسترسی": ["Save access code", "حفظ رمز الوصول"],
    "حذف کد دسترسی": ["Remove access code", "حذف رمز الوصول"],
    "بررسی نسخه جدید": ["Check for updates", "التحقق من التحديثات"],
    "دانلود به‌روزرسانی": ["Download update", "تنزيل التحديث"],
    "نصب به‌روزرسانی": ["Install update", "تثبيت التحديث"],
    "به‌روزرسانی کامل نشد. دوباره تلاش کنید.": [
      "Couldn’t complete the update. Try again.",
      "تعذّر إكمال التحديث. حاول مجددًا.",
    ],
    "کد دسترسی معتبر نیست.": [
      "The access code is invalid.",
      "رمز الوصول غير صالح.",
    ],
    "بررسی به‌روزرسانی انجام نشد.": [
      "The update check failed.",
      "تعذّر التحقق من التحديث.",
    ],
    "پاسخ به‌روزرسانی معتبر نیست.": [
      "The update response is invalid.",
      "استجابة التحديث غير صالحة.",
    ],
    "امضای نسخه مورد اعتماد نیست.": [
      "The update signature is untrusted.",
      "توقيع التحديث غير موثوق.",
    ],
    "مشخصات نسخه با این برنامه سازگار نیست.": [
      "The update is incompatible with this app.",
      "التحديث غير متوافق مع هذا التطبيق.",
    ],
    "نسخه جدیدی در دسترس نیست.": ["No update is available.", "لا يتوفر تحديث."],
    "این نسخه دیگر در دسترس نیست. نسخه‌های جدید را دوباره بررسی کنید.": [
      "This version is no longer available. Check for updates again.",
      "لم يعد هذا الإصدار متاحًا. تحقّق من التحديثات مجددًا.",
    ],
    "مجوز نصب را در تنظیمات اندروید تایید کنید و دوباره «نصب به‌روزرسانی» را بزنید.":
        [
          "Allow installation in Android settings, then select Install update again.",
          "اسمح بالتثبيت في إعدادات أندرويد، ثم اختر «تثبيت التحديث» مجددًا.",
        ],
    "فایل نسخه در دسترس نیست یا اندازه آن تغییر کرده.": [
      "The update file is unavailable or has an invalid size.",
      "ملف التحديث غير متاح أو حجمه غير صالح.",
    ],
    "اندازه فایل نامعتبر است.": [
      "The update file size is invalid.",
      "حجم ملف التحديث غير صالح.",
    ],
    "فایل دریافتی با نسخه امضاشده مطابقت ندارد.": [
      "The download does not match the signed release.",
      "الملف المُنزَّل لا يطابق الإصدار الموقّع.",
    ],
    'خاموش کردن': ['Turn off', 'إيقاف'],
    'روشن کردن': ['Turn on', 'تشغيل'],

    'توقف اتصال': ['Stop connecting', 'إيقاف الاتصال'],
    'در حال پایان‌دادن اتصال…': ['Ending connection…', 'جارٍ إنهاء الاتصال…'],
    "اتصال متوقف شد. می‌توانید دوباره تلاش کنید.": [
      "Connecting stopped. You can try again.",
      "توقّف الاتصال. يمكنك المحاولة مجددًا.",
    ],
    "توقف اتصال کامل نشد. دوباره تلاش کنید.": [
      "Couldn’t finish stopping the connection. Try again.",
      "تعذّر إكمال إيقاف الاتصال. حاول مجددًا.",
    ],
    "مهلت اتصال تمام شد. حالت اتصال دستگاه را بررسی کنید و دوباره تلاش کنید.": [
      "Connection timed out. Check pairing mode and try again.",
      "انتهت مهلة الاتصال. تحقّق من وضع اقتران الجهاز وحاول مجددًا.",
    ],

    'آخرین وضعیت: روشن': ['Last confirmed: On', 'آخر حالة مؤكدة: يعمل'],
    'آخرین وضعیت: خاموش': ['Last confirmed: Off', 'آخر حالة مؤكدة: متوقف'],
    'رنگ انتخاب‌شده': ['Selected color', 'اللون المحدد'],
    'نور': ['Brightness', 'السطوع'],
    "خانه": ["Home", "الرئيسية"],
    "خانه من": ["My home", "بيتي"],
    "روال‌ها": ["Routines", "الروتين"],
    "تنظیمات": ["Settings", "الإعدادات"],
    "افزودن": ["Add", "إضافة"],
    "افزودن به خانه": ["Add to your home", "إضافة إلى المنزل"],
    "افزودن دستگاه": ["Add device", "إضافة جهاز"],
    "افزودن اتاق": ["Add room", "إضافة غرفة"],
    "اتاق‌ها": ["Rooms", "الغرف"],
    "همه اتاق‌ها": ["All rooms", "كل الغرف"],
    "بدون اتاق": ["No room", "بلا غرفة"],
    "نام خانه": ["Home name", "اسم المنزل"],
    "نام اتاق": ["Room name", "اسم الغرفة"],
    "نام دستگاه": ["Device name", "اسم الجهاز"],
    "نام خروجی": ["Output name", "اسم المخرج"],
    "نام خروجی‌ها": ["Output names", "أسماء المخارج"],
    "ذخیره": ["Save", "حفظ"],
    "انصراف": ["Cancel", "إلغاء"],
    "بستن": ["Close", "إغلاق"],
    "بازگشت": ["Back", "رجوع"],
    "ادامه": ["Continue", "متابعة"],
    "ویرایش": ["Edit", "تعديل"],
    "حذف": ["Delete", "حذف"],
    "بررسی": ["Check", "تحقق"],
    "تلاش دوباره": ["Try again", "إعادة المحاولة"],
    "بررسی وضعیت": ["Refresh", "تحديث الحالة"],
    "تنظیمات دستگاه": ["Device settings", "إعدادات الجهاز"],
    "تنظیمات اتاق": ["Room settings", "إعدادات الغرفة"],
    "تغییر نام اتاق": ["Rename room", "تغيير اسم الغرفة"],
    "تغییر نام دستگاه": ["Rename device", "تغيير اسم الجهاز"],
    "تغییر نام خروجی": ["Rename output", "تغيير اسم المخرج"],
    "تغییر اتاق": ["Move to room", "نقل إلى غرفة"],
    "انتقال به بالا": ["Move up", "نقل إلى الأعلى"],
    "انتقال به پایین": ["Move down", "نقل إلى الأسفل"],
    "حذف اتاق": ["Delete room", "حذف الغرفة"],
    "حذف اتاق؟": ["Delete room?", "حذف الغرفة؟"],
    "حذف دستگاه": ["Remove device", "إزالة الجهاز"],
    "اشتراک‌گذاری": ["Share", "مشاركة"],
    "علاقه‌مندی‌ها": ["Favorites", "المفضلة"],
    "حذف از علاقه‌مندی‌ها": ["Remove from favorites", "إزالة من المفضلة"],
    "افزودن به علاقه‌مندی‌ها": ["Add to favorites", "إضافة إلى المفضلة"],
    "کنترل دستگاه": ["Device controls", "التحكم بالجهاز"],
    "روشن": ["On", "يعمل"],
    "خاموش": ["Off", "متوقف"],
    "در دسترس نیست": ["Unavailable", "غير متاح"],
    "دریافت نشده": ["Not received", "لم تُستلم"],
    "وضعیت دریافت نشده": ["State not received", "لم تُستلم الحالة"],
    "در حال بررسی وضعیت…": ["Checking status…", "جارٍ التحقق من الحالة…"],
    "در حال انجام…": ["Working…", "جارٍ التنفيذ…"],
    "در حال تازه‌سازی": ["Refreshing", "جارٍ التحديث"],
    "در حال برقراری اتصال…": ["Connecting…", "جارٍ الاتصال…"],
    "در حال تازه‌سازی؛ کنترل‌های آماده قابل استفاده‌اند.": [
      "Refreshing. Ready controls remain available.",
      "جارٍ التحديث. تظل عناصر التحكم الجاهزة متاحة.",
    ],
    "آخرین مقدار ثبت‌شده": ["Last known reading", "آخر قراءة معروفة"],
    "دما": ["Temperature", "درجة الحرارة"],
    "رطوبت": ["Humidity", "الرطوبة"],
    "تشخیص حضور": ["Presence", "الحضور"],
    "در / پنجره": ["Door / window", "باب / نافذة"],
    "حضور تشخیص داده شد": ["Presence detected", "تم رصد حضور"],
    "حضوری تشخیص داده نشده": ["No presence detected", "لم يُرصد حضور"],
    "بسته": ["Closed", "مغلق"],
    "باز": ["Open", "مفتوح"],
    "دریافت دوباره": ["Refresh reading", "تحديث القراءة"],
    "برق وصل است": ["Power on", "التيار موصول"],
    "برق قطع است": ["Power off", "التيار مفصول"],
    "زبان برنامه": ["App language", "لغة التطبيق"],
    "پیش‌فرض": ["Default", "الافتراضية"],
    "خانه و مانیسا": ["Your home", "منزلك"],
    "تنظیمات کم‌استفاده اینجا می‌مانند تا صفحه کنترل ساده بماند.": [
      "Manage your home and preferences.",
      "إدارة منزلك وتفضيلاتك.",
    ],
    "دستگاه‌های اضافه‌شده": ["Added devices", "الأجهزة المضافة"],
    "اتصال به شبکه خانه": ["Home network connection", "الاتصال بشبكة المنزل"],
    "برای کنترل دستگاه‌ها، گوشی را به شبکه خانه وصل کنید.": [
      "Connect your phone to your home network to control devices.",
      "صِل هاتفك بشبكة المنزل للتحكم بالأجهزة.",
    ],
    "راهنمای پشتیبانی": ["Support information", "معلومات الدعم"],
    "برای گزارش مشکل اتصال، اطلاعات فنی را از صفحه دستگاه بردارید.": [
      "When reporting a connection issue, include the details from the device screen.",
      "عند الإبلاغ عن مشكلة في الاتصال، أرفق التفاصيل من شاشة الجهاز.",
    ],
    "مثلاً خانه ما": ["For example, Our home", "مثلاً، منزلنا"],
    "مثلاً پذیرایی یا اتاق خواب": [
      "For example, Living room or Bedroom",
      "مثلاً، المعيشة أو غرفة النوم",
    ],
    "مثلاً کلید پذیرایی": [
      "For example, Living room switch",
      "مثلاً، مفتاح المعيشة",
    ],
    "تغییرات ذخیره نشد. دوباره تلاش کنید.": [
      "Couldn’t save changes. Try again.",
      "تعذّر حفظ التغييرات. حاول مجددًا.",
    ],
    "نام خانه را وارد کنید.": ["Enter a home name.", "أدخل اسم المنزل."],
    "نام اتاق را وارد کنید.": ["Enter a room name.", "أدخل اسم الغرفة."],
    "اتاقی با این نام وجود دارد.": [
      "A room with this name already exists.",
      "توجد غرفة بهذا الاسم.",
    ],
    "سناریوها": ["Scenes", "المشاهد"],
    "سناریو": ["Scene", "مشهد"],
    "سناریوی جدید": ["New scene", "مشهد جديد"],
    "زمان‌بندی‌ها": ["Schedules", "الجداول"],
    "زمان‌بندی جدید": ["New schedule", "جدول جديد"],
    "نام سناریو": ["Scene name", "اسم المشهد"],
    "اجرا": ["Run", "تشغيل"],
    "یک لمس، چند تغییر": [
      "One tap, several changes",
      "لمسة واحدة، عدة تغييرات",
    ],
    "خانه با سبک زندگی تو هماهنگ می‌شود": [
      "Your home, in your rhythm",
      "منزلك على إيقاعك",
    ],
    "با سناریوها چند دستگاه را هم‌زمان کنترل کنید و برای اجرای آن‌ها زمان بگذارید.":
        [
          "Control several devices at once with a scene, or schedule it to run later.",
          "تحكّم في عدة أجهزة معًا باستخدام مشهد، أو جدوِل تشغيله.",
        ],
    "دیدن سناریوها": ["View scenes", "عرض المشاهد"],
    "دیدن زمان‌بندی‌ها": ["View schedules", "عرض الجداول"],
    "تنظیمات چند دستگاه را ذخیره کنید و با یک لمس اجرا کنید.": [
      "Save settings for several devices and run them with one tap.",
      "احفظ إعدادات عدة أجهزة وشغّلها بلمسة واحدة.",
    ],
    "روزها و ساعت اجرای سناریو را مشخص کنید.": [
      "Choose the days and time to run a scene.",
      "اختر أيام تشغيل المشهد ووقته.",
    ],
    "زمان‌بندی‌ها روی همین گوشی و هنگام فعال بودن مانیسا اجرا می‌شوند. فرمان ناموفق خودکار تکرار نمی‌شود.":
        [
          "Schedules run on this phone while Manisa is active. Failed commands are not retried automatically.",
          "تعمل الجداول على هذا الهاتف أثناء نشاط مانيسا. لا تُعاد الأوامر التي لم تنجح تلقائيًا.",
        ],
    "روال‌های قابل پیش‌بینی": ["Your daily routines", "روتينك اليومي"],
    "روز و ساعت اجرای سناریو را انتخاب کنید.": [
      "Choose when to run a saved scene.",
      "اختر موعد تشغيل مشهد محفوظ.",
    ],
    "هنوز سناریویی نساخته‌اید.": [
      "You haven’t created any scenes yet.",
      "لم تنشئ أي مشهد بعد.",
    ],
    "هنوز زمان‌بندی‌ای ندارید.": [
      "You haven’t set up any schedules yet.",
      "لم تُعِدّ أي جدول بعد.",
    ],
    "ابتدا یک سناریو بسازید و سپس زمان اجرای آن را مشخص کنید.": [
      "Create a scene first, then choose when it runs.",
      "أنشئ مشهدًا أولًا، ثم حدّد موعد تشغيله.",
    ],
    "مثلاً برای روشن‌کردن چراغ‌های مطالعه، یک سناریو بسازید.": [
      "For example, create a scene to turn on your reading lights.",
      "مثلًا، أنشئ مشهدًا لتشغيل إضاءة القراءة.",
    ],
    "در سناریو، روشن یا خاموش بودن خروجی‌ها، شدت نور و رنگ را ذخیره کنید.": [
      "In a scene, save the on/off state, brightness, and color of your outputs.",
      "احفظ حالة تشغيل المخارج وإيقافها والسطوع واللون في مشهد.",
    ],
    "خروجی‌هایی را انتخاب کنید که این سناریو کنترل می‌کند.": [
      "Choose which outputs this scene controls.",
      "اختر المخارج التي يتحكم فيها هذا المشهد.",
    ],
    "تغییر خروجی‌ها": ["Change outputs", "تغيير المخارج"],
    "هنوز خروجی قابل‌کنترلی اضافه نشده است.": [
      "No controllable outputs yet.",
      "لا توجد مخارج قابلة للتحكم بعد.",
    ],
    "حذف خروجی از سناریو": [
      "Remove output from scene",
      "إزالة المخرج من المشهد",
    ],
    "خروجی حذف‌شده یا در دسترس نیست": [
      "Output removed or unavailable",
      "المخرج محذوف أو غير متاح",
    ],
    "تنظیم شدت نور": ["Set brightness", "تعيين السطوع"],
    "تنظیم رنگ": ["Set color", "تعيين اللون"],
    "این تنظیمات فقط هنگام اجرای سناریو اعمال می‌شوند.": [
      "These settings apply only when the scene runs.",
      "تُطبق هذه الإعدادات عند تشغيل المشهد فقط.",
    ],
    "اگر خاموش باشد، شدت نور تغییر نمی‌کند.": [
      "Brightness is unchanged when the output is off.",
      "لا يتغير السطوع عندما يكون المخرج متوقفًا.",
    ],
    "رنگ دلخواه سناریو؛ فقط هنگام اجرا اعمال می‌شود.": [
      "Scene color; applied only when it runs.",
      "لون المشهد؛ يُطبق عند التشغيل فقط.",
    ],
    "قابلیت نور تغییر کرده؛ حذف تنظیمات نور از این خروجی": [
      "Lighting capability changed; remove these lighting settings",
      "تغيرت إمكانات الإضاءة؛ أزل إعدادات الإضاءة هذه",
    ],
    "تغییرات ذخیره نشده‌اند": ["Unsaved changes", "تغييرات غير محفوظة"],
    "بدون ذخیره تغییرات خارج می‌شوید؟": [
      "Leave without saving your changes?",
      "هل تريد الخروج دون حفظ تغييراتك؟",
    ],
    "ادامه ویرایش": ["Keep editing", "متابعة التعديل"],
    "خروج بدون ذخیره": ["Discard changes", "تجاهل التغييرات"],
    "حذف سناریو؟": ["Delete scene?", "حذف المشهد؟"],
    "سناریو حذف نشد. دوباره تلاش کنید.": [
      "Couldn’t delete the scene. Try again.",
      "تعذّر حذف المشهد. حاول مجددًا.",
    ],
    "زمان‌بندی ذخیره نشد. دوباره تلاش کنید.": [
      "Couldn’t save the schedule. Try again.",
      "تعذّر حفظ الجدول. حاول مجددًا.",
    ],
    "زمان‌بندی روی همین گوشی اجرا می‌شود. اجرای عقب‌افتاده فقط تا ۱۰ دقیقه جبران می‌شود و فرمان دوبار پخش نمی‌شود.":
        [
          "Schedules run on this phone. Missed runs can be recovered for up to 10 minutes; commands are not duplicated.",
          "تعمل الجداول على هذا الهاتف. يمكن تعويض التشغيل الفائت خلال 10 دقائق؛ لا تُكرر الأوامر.",
        ],
    "در حال اجرا و بررسی وضعیت خروجی‌ها…": [
      "Running the scene and checking the outputs…",
      "جارٍ تشغيل المشهد والتحقق من حالة المخارج…",
    ],
    "توقف ادامه اجرا": ["Stop remaining actions", "إيقاف الإجراءات المتبقية"],
    "تلاش مجدد موارد تاییدنشده": [
      "Retry unconfirmed actions",
      "إعادة المحاولة للإجراءات غير المؤكدة",
    ],
    "ممکن است بعضی فرمان‌ها اجرا شده باشند. با تلاش دوباره، همان تنظیمات دوباره به دستگاه فرستاده می‌شود.":
        [
          "Some commands may have run. Retrying sends the same settings to the device again.",
          "ربما نُفّذت بعض الأوامر. تعيد المحاولة إرسال الإعدادات نفسها إلى الجهاز.",
        ],
    "نور پس‌زمینه کلیدها": ["Switch backlights", "إضاءة المفاتيح الخلفية"],
    "رنگ خانه": ["Home color", "لون المنزل"],
    "رنگ این اتاق": ["Room color", "لون الغرفة"],
    "استفاده از رنگ خانه": ["Use home color", "استخدام لون المنزل"],
    "رنگ جداگانه": ["Custom color", "لون مخصص"],
    "اعمال رنگ": ["Apply color", "تطبيق اللون"],
    "انتخاب کلیدها": ["Choose switches", "اختيار المفاتيح"],
    "خروجی‌های مربوط به نور پس‌زمینه را انتخاب کنید.": [
      "Choose the outputs that control switch backlights.",
      "اختر المخارج التي تتحكم في الإضاءة الخلفية للمفاتيح.",
    ],
    "هیچ کلیدی انتخاب نشده است.": [
      "No switches selected.",
      "لم يتم اختيار مفاتيح.",
    ],
    "رنگ ذخیره نشده است.": ["No color saved.", "لم يُحفظ لون."],
    "برای فرستادن رنگ به کلیدها، «اعمال رنگ» را بزنید.": [
      "Tap Apply color to send the color to the switches.",
      "اضغط على «تطبيق اللون» لإرسال اللون إلى المفاتيح.",
    ],
    "در حال اعمال رنگ…": ["Applying color…", "جارٍ تطبيق اللون…"],
    "تنظیمات ذخیره نشد. دوباره تلاش کنید.": [
      "Couldn’t save settings. Try again.",
      "تعذّر حفظ الإعدادات. حاول مجددًا.",
    ],
    "تنظیمات بارگیری نشد. دوباره تلاش کنید.": [
      "Couldn’t load settings. Try again.",
      "تعذّر تحميل الإعدادات. حاول مجددًا.",
    ],
    "شدت نور": ["Brightness", "السطوع"],
    "شدت نور دریافت نشده": ["Brightness not received", "لم يُستلم السطوع"],
    "رنگ نور": ["Light color", "لون الإضاءة"],
    "رنگ فعلی دریافت نشده": [
      "Current color not received",
      "لم يُستلم اللون الحالي",
    ],
    "رنگ نیاز به به‌روزرسانی دارد": [
      "Color needs refreshing",
      "يلزم تحديث اللون",
    ],
    "دریافت رنگ": ["Refresh color", "تحديث اللون"],
    "سفید": ["White", "أبيض"],
    "قرمز": ["Red", "أحمر"],
    "نارنجی": ["Orange", "برتقالي"],
    "زرد": ["Yellow", "أصفر"],
    "سبز": ["Green", "أخضر"],
    "آبی": ["Blue", "أزرق"],
    "بنفش": ["Purple", "بنفسجي"],
    "افزودن دستگاه یا اتاق": ["Add a device or room", "إضافة جهاز أو غرفة"],
    "کد روی دستگاه یا جعبه را اسکن کنید.": [
      "Scan the code on the device or box.",
      "امسح الرمز على الجهاز أو العلبة.",
    ],
    "برای دسته‌بندی دستگاه‌ها اتاق بسازید.": [
      "Group devices by room.",
      "نظّم أجهزتك حسب الغرفة.",
    ],
    "دستگاه‌های خانه را از همین‌جا کنترل کنید.": [
      "Control your home devices from here.",
      "تحكّم في أجهزة منزلك من هنا.",
    ],
    "روش‌های دیگر": ["Other options", "خيارات أخرى"],
    "مشاهده وضعیت": ["View readings", "عرض القراءات"],
    "هنوز دستگاهی به این اتاق اضافه نکرده‌اید": [
      "No devices in this room yet",
      "لم تضف أي جهاز إلى هذه الغرفة بعد",
    ],
    "در حال بارگیری اطلاعات خانه…": [
      "Loading your home…",
      "جارٍ تحميل بيانات المنزل…",
    ],
    "بررسی کنترل‌های دستگاه": [
      "Check device controls",
      "التحقق من عناصر التحكم بالجهاز",
    ],
    "کد اتصال": ["Setup code", "رمز الإعداد"],
    "آماده‌سازی دستگاه": ["Prepare device", "تجهيز الجهاز"],
    "وای‌فای خانه": ["Home Wi-Fi", "شبكة واي فاي المنزل"],
    "اسکن کد QR": ["Scan QR code", "مسح رمز QR"],
    "کد QR روی دستگاه یا جعبه را اسکن کنید. هنگام درخواست، به دوربین اجازه دهید.":
        [
          "Scan the QR code on the device or box. Allow camera access when prompted.",
          "امسح رمز QR على الجهاز أو العلبة. اسمح بالوصول إلى الكاميرا عند الطلب.",
        ],
    "خواندن تگ NFC": ["Read NFC tag", "قراءة علامة NFC"],
    "واردکردن کد": ["Enter setup code", "إدخال رمز الإعداد"],
    "متن کد QR": ["QR code text", "نص رمز QR"],
    "دستگاه اشتراکی": ["Shared device", "جهاز مشترك"],
    "کد QR موقت را از گوشی صاحب دستگاه اسکن کنید. وارد کردن رمز وای‌فای لازم نیست.":
        [
          "Scan the temporary QR code on the owner’s phone. You don’t need the Wi-Fi password.",
          "امسح رمز QR المؤقت على هاتف مالك الجهاز. لا تحتاج إلى كلمة مرور واي فاي.",
        ],
    "دستگاه را روشن و گوشی را نزدیک آن نگه دارید.": [
      "Keep the device on and your phone nearby.",
      "أبقِ الجهاز قيد التشغيل والهاتف قريبًا منه.",
    ],
    "گوشی را به شبکه دستگاه وصل کنید و از کد معتبر استفاده کنید. بازنشانی دستگاه لازم نیست.":
        [
          "Connect to the device’s network and use a valid code. A device reset isn’t needed.",
          "صِل الهاتف بشبكة الجهاز واستخدم رمزًا صالحًا. لا حاجة إلى إعادة ضبط الجهاز.",
        ],
    "طبق راهنمای دستگاه، حالت اتصال را فعال کنید. بازنشانی کارخانه تنظیمات دستگاه را پاک می‌کند.":
        [
          "Follow the device guide to turn on pairing mode. A factory reset clears device settings.",
          "اتبع دليل الجهاز لتفعيل وضع الاقتران. تؤدي إعادة ضبط المصنع إلى مسح إعدادات الجهاز.",
        ],
    "بلوتوث و وای‌فای را روشن کنید. در صورت درخواست، دسترسی به دستگاه‌های نزدیک را بدهید. در نسخه‌های قدیمی اندروید ممکن است مجوز موقعیت مکانی هم لازم باشد.":
        [
          "Turn on Bluetooth and Wi-Fi. Allow access to nearby devices when prompted. Older Android versions may also ask for location access.",
          "شغّل البلوتوث وواي فاي. اسمح بالوصول إلى الأجهزة القريبة عند الطلب. قد تطلب إصدارات أندرويد الأقدم إذن الموقع أيضًا.",
        ],
    "شبکه خانه را انتخاب کنید. بیشتر دستگاه‌ها با وای‌فای ۲٫۴ گیگاهرتز کار می‌کنند.":
        [
          "Choose your home network. Most devices work with 2.4 GHz Wi-Fi.",
          "اختر شبكة المنزل. تعمل معظم الأجهزة مع واي فاي بتردد ٢٫٤ غيغاهرتز.",
        ],
    "استفاده از وای‌فای متصل گوشی": [
      "Use phone's current Wi-Fi",
      "استخدام شبكة واي فاي الهاتف الحالية",
    ],
    "نمایش شبکه‌های وای‌فای": ["Show Wi-Fi networks", "عرض شبكات واي فاي"],
    "انتخاب وای‌فای": ["Choose Wi-Fi", "اختيار شبكة واي فاي"],
    "نام شبکه وای‌فای": ["Wi-Fi network name", "اسم شبكة واي فاي"],
    "رمز وای‌فای": ["Wi-Fi password", "كلمة مرور واي فاي"],
    "نمایش رمز": ["Show password", "إظهار كلمة المرور"],
    "پنهان‌کردن رمز": ["Hide password", "إخفاء كلمة المرور"],
    "ذخیره رمز روی این گوشی": [
      "Save password on this phone",
      "حفظ كلمة المرور على هذا الهاتف",
    ],
    "پاک‌کردن رمز ذخیره‌شده این شبکه": [
      "Forget this network's saved password",
      "نسيان كلمة مرور هذه الشبكة المحفوظة",
    ],
    "رمز ذخیره‌شده پاک شد.": [
      "Saved password removed.",
      "أُزيلت كلمة المرور المحفوظة.",
    ],
    "رمز ذخیره‌شده حذف نشد. دوباره تلاش کنید.": [
      "Couldn’t remove the saved password. Try again.",
      "تعذّر حذف كلمة المرور المحفوظة. حاول مجددًا.",
    ],
    "دستگاه اضافه شد، اما رمز وای‌فای ذخیره نشد.": [
      "Device added. Couldn’t save the Wi-Fi password.",
      "أُضيف الجهاز، لكن تعذّر حفظ كلمة مرور واي فاي.",
    ],
    "لغو جست‌وجو": ["Cancel search", "إلغاء البحث"],
    "اتصال دستگاه": ["Connect device", "توصيل الجهاز"],
    "در حال اتصال…": ["Connecting…", "جارٍ الاتصال…"],
    "در حال اتصال دستگاه… گوشی را نزدیک آن نگه دارید.": [
      "Connecting… Keep your phone close to the device.",
      "جارٍ توصيل الجهاز… أبقِ هاتفك قريبًا منه.",
    ],
    "در حال ذخیره دستگاه…": ["Saving device…", "جارٍ حفظ الجهاز…"],
    "در حال ذخیره…": ["Saving…", "جارٍ الحفظ…"],
    "ذخیره دوباره": ["Retry saving", "إعادة محاولة الحفظ"],
    "دستگاه اضافه شد": ["Device added", "أُضيف الجهاز"],
    "اتصال دستگاه کامل نشد": [
      "Couldn’t finish connecting",
      "تعذّر إكمال توصيل الجهاز",
    ],
    "دستگاه متصل شد. اطلاعات آن ذخیره نشد.": [
      "The device connected, but its details couldn’t be saved.",
      "اتصل الجهاز، لكن تعذّر حفظ بياناته.",
    ],
    "کد دریافت شد": ["Code received", "تم استلام الرمز"],
    "کد روی دستگاه را اسکن کنید": [
      "Scan the code on the device",
      "امسح الرمز على الجهاز",
    ],
    "کد QR معتبر Matter را اسکن کنید یا متن آن را وارد کنید.": [
      "Scan a valid Matter QR code or enter its text.",
      "امسح رمز QR صالحًا لـ Matter، أو أدخل نصّه.",
    ],
    "نام دستگاه، کد اتصال و نام شبکه وای‌فای را بررسی کنید.": [
      "Check the device name, setup code, and Wi-Fi network name.",
      "تحقّق من اسم الجهاز ورمز الإعداد واسم شبكة واي فاي.",
    ],
    "کد QR دستگاه را داخل کادر قرار دهید.": [
      "Place the device’s QR code inside the frame.",
      "ضع رمز QR الخاص بالجهاز داخل الإطار.",
    ],
    "اشتراک‌گذاری دستگاه": ["Share device", "مشاركة الجهاز"],
    "کد را فقط به فرد مورد اعتماد نشان دهید. او می‌تواند از گوشی خودش دستگاه را کنترل کند.":
        [
          "Share the code only with someone you trust. They’ll be able to control this device from their phone.",
          "شارك الرمز مع شخص تثق به فقط. سيتمكّن من التحكم في الجهاز من هاتفه.",
        ],
    "هر دو گوشی را به شبکه خانه وصل کنید. در گوشی دوم، «افزودن دستگاه» و سپس «دستگاه اشتراکی» را انتخاب کنید و کد را اسکن کنید.":
        [
          "Connect both phones to the home network. On the second phone, choose Add device and then Shared device. Scan the code.",
          "صِل الهاتفين بشبكة المنزل. على الهاتف الثاني، اختر «إضافة جهاز» ثم «جهاز مشترك»، وامسح الرمز.",
        ],
    "کد تا ۳ دقیقه معتبر است. دسترسی با بستن این صفحه باقی می‌ماند و از گوشی دوم مدیریت یا حذف می‌شود.":
        [
          "The code is valid for up to 3 minutes. Access stays active after you close this screen and can be managed or removed from the second phone.",
          "الرمز صالح لمدة تصل إلى ٣ دقائق. يبقى الوصول متاحًا بعد إغلاق الشاشة، ويمكن إدارته أو إزالته من الهاتف الثاني.",
        ],
    "دستگاه حذف را تایید نکرد.": [
      "The device didn’t confirm removal.",
      "لم يؤكّد الجهاز الإزالة.",
    ],
    "اطلاعات فنی برای پشتیبانی": [
      "Technical details for support",
      "تفاصيل فنية للدعم",
    ],
    "راهنمای اتصال": ["Connection help", "مساعدة الاتصال"],
    "برای تشخیص هر خروجی، آن را با دکمه «امتحان این خروجی» آزمایش کنید.": [
      "To identify an output, select Test this output.",
      "للتعرّف على المخرج، اختر «اختبار هذا المخرج».",
    ],
    "رنگ خانه · قابل تغییر برای هر اتاق": [
      "Home color · Customize each room",
      "لون المنزل · تخصيص لكل غرفة",
    ],
    "وضعیت تازه برق یا باتری دریافت نشد. دوباره تلاش کنید.": [
      "Couldn’t get a new power or battery reading. Try again.",
      "تعذّر الحصول على قراءة جديدة للطاقة أو البطارية. حاول مجددًا.",
    ],
    "این دستگاه حذف شده است.": [
      "This device has been removed.",
      "أُزيل هذا الجهاز.",
    ],
    "باتری نیاز به تعویض دارد": [
      "Battery needs replacing",
      "يلزم استبدال البطارية",
    ],
    "باتری و تغذیه": ["Battery and power", "البطارية والطاقة"],
    "بازگشت به خانه": ["Back to home", "العودة إلى الرئيسية"],
    "بررسی ارتباط": ["Check connection", "التحقق من الاتصال"],
    "در حال دریافت اطلاعات تغذیه…": [
      "Reading power information…",
      "جارٍ قراءة معلومات الطاقة…",
    ],
    "آخرین مقادیر ثبت‌شده نمایش داده می‌شوند.": [
      "Showing the last known readings.",
      "تُعرض آخر القراءات المعروفة.",
    ],
    "اطلاعات خانه بارگیری نشد. دوباره تلاش کنید.": [
      "Couldn’t load your home. Try again.",
      "تعذّر تحميل بيانات المنزل. حاول مجددًا.",
    ],
    "دستگاه پیدا نشد. گوشی را نزدیک دستگاه ببرید و بلوتوث و حالت اتصال دستگاه را بررسی کنید.":
        [
          "Device not found. Move your phone closer and check Bluetooth and the device’s pairing mode.",
          "لم يُعثر على الجهاز. قرّب الهاتف وتحقّق من البلوتوث ووضع اقتران الجهاز.",
        ],
    "حذف تایید نشد و دستگاه هنوز در فهرست است. اتصال را بررسی کنید و دوباره تلاش کنید.":
        [
          "Removal wasn’t confirmed. The device is still listed. Check its connection and try again.",
          "لم تتأكد الإزالة. لا يزال الجهاز في القائمة. تحقّق من اتصاله وحاول مجددًا.",
        ],
    "تغییر وضعیت تایید نشد. وضعیت دستگاه را دوباره بررسی کنید.": [
      "Couldn’t confirm the change. Refresh the device status.",
      "تعذّر تأكيد التغيير. حدّث حالة الجهاز.",
    ],
    "مقدار تازه‌ای از سنسور دریافت نشد. اتصال دستگاه را بررسی کنید و دوباره تلاش کنید.":
        [
          "Couldn’t get a new sensor reading. Check the device connection and try again.",
          "تعذّر الحصول على قراءة جديدة من المستشعر. تحقّق من اتصال الجهاز وحاول مجددًا.",
        ],
    "رنگ جدید تایید نشد. برای دیدن رنگ دستگاه، وضعیت را دوباره بررسی کنید.": [
      "Couldn’t confirm the new color. Refresh to see the device’s current color.",
      "تعذّر تأكيد اللون الجديد. حدّث الحالة لمعرفة اللون الحالي للجهاز.",
    ],
    "شدت نور جدید تایید نشد. وضعیت دستگاه را دوباره بررسی کنید.": [
      "Couldn’t confirm the brightness change. Refresh the device status.",
      "تعذّر تأكيد تغيير السطوع. حدّث حالة الجهاز.",
    ],
    "کنترل‌های جدید دستگاه ذخیره نشدند. وضعیت را دوباره بررسی کنید.": [
      "Couldn’t save the device’s new controls. Refresh its status.",
      "تعذّر حفظ عناصر التحكم الجديدة للجهاز. حدّث حالته.",
    ],
    "وضعیت تازه‌ای دریافت نشد. برق دستگاه و اتصال به شبکه خانه را بررسی کنید.":
        [
          "Couldn’t get updated status. Check device power and the home network connection.",
          "تعذّر الحصول على حالة محدّثة. تحقّق من طاقة الجهاز واتصاله بشبكة المنزل.",
        ],
    "مانیسا نتوانست اتصال را برقرار کند. مجوزهای برنامه را بررسی کنید و دوباره تلاش کنید.":
        [
          "Manisa couldn’t connect. Check the app permissions and try again.",
          "تعذّر على مانيسا الاتصال. تحقّق من أذونات التطبيق وحاول مجددًا.",
        ],
    "این مرحله کامل نشد. اتصال و مجوزهای برنامه را بررسی کنید و دوباره تلاش کنید.":
        [
          "Couldn’t complete this step. Check your connection and app permissions, then try again.",
          "تعذّر إكمال هذه الخطوة. تحقّق من الاتصال وأذونات التطبيق وحاول مجددًا.",
        ],
    "نام ذخیره نشد. دوباره تلاش کنید.": [
      "Couldn’t save the name. Try again.",
      "تعذّر حفظ الاسم. حاول مجددًا.",
    ],
    "برای هر خروجی یک نام وارد کنید.": [
      "Enter a name for each output.",
      "أدخل اسمًا لكل مخرج.",
    ],
    "نام خروجی‌ها ذخیره نشد. دوباره تلاش کنید.": [
      "Couldn’t save the output names. Try again.",
      "تعذّر حفظ أسماء المخارج. حاول مجددًا.",
    ],
    "رمز ذخیره‌شده در دسترس نیست. رمز وای‌فای را وارد کنید.": [
      "Couldn’t read the saved password. Enter the Wi-Fi password.",
      "تعذّرت قراءة كلمة المرور المحفوظة. أدخل كلمة مرور واي فاي.",
    ],
    "در حال دریافت وای‌فای متصل گوشی…": [
      "Reading the phone's connected Wi-Fi…",
      "جارٍ قراءة شبكة واي فاي الهاتف…",
    ],
    "شبکه فعلی گوشی انتخاب شد. رمز وای‌فای را وارد کنید.": [
      "Your phone’s current network is selected. Enter the Wi-Fi password.",
      "تم اختيار شبكة الهاتف الحالية. أدخل كلمة مرور واي فاي.",
    ],
    "شبکه فعلی گوشی و رمز ذخیره‌شده انتخاب شدند.": [
      "Your phone’s current network and saved password are selected.",
      "تم اختيار شبكة الهاتف الحالية وكلمة المرور المحفوظة.",
    ],
    "شبکه فعلی گوشی شناسایی نشد. شبکه را انتخاب کنید یا نام آن را وارد کنید.": [
      "Couldn’t detect the phone’s current network. Choose a network or enter its name.",
      "تعذّر تحديد شبكة الهاتف الحالية. اختر شبكة أو أدخل اسمها.",
    ],
    "کنترل تک‌خروجی": ["Single-output control", "تحكم بمخرج واحد"],
    "در انتظار شناسایی قابلیت‌ها": [
      "Discovering capabilities",
      "جارٍ اكتشاف الإمكانات",
    ],
    "سنسور حضور": ["Presence sensor", "مستشعر حضور"],
    "سنسور در و پنجره": ["Door and window sensor", "مستشعر باب ونافذة"],
    "سنسور چندمنظوره": ["Multi-purpose sensor", "مستشعر متعدد الأغراض"],
    "سنسور محیطی": ["Climate sensor", "مستشعر المناخ"],
    "پریز هوشمند": ["Smart socket", "مقبس ذكي"],
    "دستگاه چندمنظوره": ["Multi-function device", "جهاز متعدد الوظائف"],
    "اندازه‌گیری‌ها و کنترل‌ها در صفحه وسیله": [
      "Readings and controls in device details",
      "القراءات والتحكم في تفاصيل الجهاز",
    ],
    "ساخت اتاق": ["Create room", "إنشاء غرفة"],
    "همه‌چیز آماده است": ["Everything is ready", "كل شيء جاهز"],
    "آماده افزودن اولین دستگاه": [
      "Ready to add the first device",
      "يمكنك الآن إضافة أول جهاز",
    ],
    "در حال بررسی وضعیت دستگاه‌ها…": [
      "Checking device status…",
      "جارٍ التحقق من حالة الأجهزة…",
    ],
    "ارتباط خانه آماده نیست": [
      "Home connection is not ready",
      "اتصال المنزل غير جاهز",
    ],
    "در حال بازیابی ارتباط": ["Reconnecting", "جارٍ إعادة الاتصال"],
    "کنترل‌های آماده همچنان قابل استفاده‌اند.": [
      "Ready controls remain available.",
      "تظل عناصر التحكم الجاهزة متاحة.",
    ],
    "برای برقراری اتصال دوباره تلاش کنید.": [
      "Try connecting again.",
      "حاول الاتصال مجددًا.",
    ],
    "دستگاه را اضافه کنید تا از همین صفحه آن را کنترل کنید.": [
      "Add a device to control it from this screen.",
      "أضف جهازًا للتحكم فيه من هذه الشاشة.",
    ],
    "آخرین شبکه‌های دیده‌شده؛ اسکن تازه فعلاً در دسترس نیست.": [
      "Last seen networks. A fresh scan is not available right now.",
      "آخر الشبكات المرصودة. لا يتوفر مسح جديد حاليًا.",
    ],
    "آخرین وضعیت دستگاه‌ها نمایش داده می‌شود. مانیسا دوباره اتصال را بررسی می‌کند.":
        [
          "Showing the last known status. Manisa will check the connection again.",
          "تُعرض آخر حالة معروفة للأجهزة. سيتحقق مانيسا من الاتصال مجددًا.",
        ],
    "آماده‌سازی": ["Preparation", "التجهيز"],
    "اتاق جدید": ["New room", "غرفة جديدة"],
    "ارتباط آماده نیست": ["Connection not ready", "الاتصال غير جاهز"],
    "اتصال دستگاه قطع شده است. برق و اتصال آن به شبکه خانه را بررسی کنید.": [
      "The device is disconnected. Check its power and home network connection.",
      "انقطع اتصال الجهاز. تحقّق من طاقته واتصاله بشبكة المنزل.",
    ],
    "امتحان این خروجی": ["Test this output", "اختبار هذا المخرج"],
    "انتخاب رنگ از طیف": ["Choose a spectrum color", "اختيار لون من الطيف"],
    "مقادیر دستگاه": ["Device readings", "قراءات الجهاز"],
    "انرژی مصرف‌شده": ["Energy used", "الطاقة المستهلكة"],
    "به‌روزرسانی تغذیه": ["Refresh power status", "تحديث حالة الطاقة"],
    "تایید شد": ["Confirmed", "مؤكد"],
    "تایید نشد": ["Not confirmed", "غير مؤكد"],
    "تا پایان اعتبار قبلی صبر کن": [
      "Wait for the previous code to expire",
      "انتظر انتهاء صلاحية الرمز السابق",
    ],
    "تنظیمات خروجی": ["Output settings", "إعدادات المخرج"],
    "توان فعلی": ["Current power", "القدرة الحالية"],
    "جریان": ["Current", "التيار"],
    "جمعه": ["Friday", "الجمعة"],
    "دست‌کم یک روز را انتخاب کنید.": [
      "Choose at least one day.",
      "اختر يومًا واحدًا على الأقل.",
    ],
    "حذف از این گوشی": ["Remove from this phone", "إزالة من هذا الهاتف"],
    "حذف فقط از این گوشی؟": [
      "Remove from this phone only?",
      "الإزالة من هذا الهاتف فقط؟",
    ],
    "این دستگاه از مانیسا حذف شود؟": [
      "Remove this device from Manisa?",
      "هل تريد إزالة هذا الجهاز من مانيسا؟",
    ],
    "خاموش شود": ["Turn off", "إيقاف"],
    "خروجی": ["Output", "مخرج"],
    "در حال آماده‌سازی…": ["Preparing…", "جارٍ التجهيز…"],
    "در حال اتصال": ["Connecting", "جارٍ الاتصال"],
    "در حال امتحان…": ["Testing…", "جارٍ الاختبار…"],
    "در حال انجام": ["Working", "جارٍ التنفيذ"],
    "در حال بررسی…": ["Checking…", "جارٍ التحقق…"],
    "در حال جست‌وجو…": ["Searching…", "جارٍ البحث…"],
    "در حال خواندن زمان‌بندی‌ها…": [
      "Loading schedules…",
      "جارٍ تحميل الجداول…",
    ],
    "در حال خواندن سناریوها…": ["Loading scenes…", "جارٍ تحميل المشاهد…"],
    "در حال دریافت…": ["Reading…", "جارٍ الاستلام…"],
    "در دسترس": ["Available", "متاح"],
    "دوشنبه": ["Monday", "الاثنين"],
    "رنگ انتخاب‌شده برای سناریو": ["Selected scene color", "لون المشهد المحدد"],
    "رنگ فعلی دستگاه": ["Current device color", "اللون الحالي للجهاز"],
    "روشن شود": ["Turn on", "تشغيل"],
    "زمان‌بندی‌ها بارگیری نشدند. دوباره تلاش کنید.": [
      "Couldn’t load schedules. Try again.",
      "تعذّر تحميل الجداول. حاول مجددًا.",
    ],
    "ساخت کد موقت": ["Create temporary code", "إنشاء رمز مؤقت"],
    "سناریو ذخیره نشد. دوباره تلاش کنید.": [
      "Couldn’t save the scene. Try again.",
      "تعذّر حفظ المشهد. حاول مجددًا.",
    ],
    "سناریوها بارگیری نشدند. دوباره تلاش کنید.": [
      "Couldn’t load scenes. Try again.",
      "تعذّر تحميل المشاهد. حاول مجددًا.",
    ],
    "سناریوی حذف‌شده": ["Deleted scene", "مشهد محذوف"],
    "سه‌شنبه": ["Tuesday", "الثلاثاء"],
    "شبکه‌ای پیدا نشد. دوباره جست‌وجو کنید یا نام شبکه را وارد کنید.": [
      "No networks found. Search again or enter the network name.",
      "لم يُعثر على شبكات. ابحث مجددًا أو أدخل اسم الشبكة.",
    ],
    "شنبه": ["Saturday", "السبت"],
    "متوقف شد": ["Stopped", "متوقف"],
    "مثلاً خروجی ۱ اتاق کودک": [
      "For example, Bedroom output 1",
      "مثلاً، المخرج 1 لغرفة الطفل",
    ],
    "مصرف برق": ["Energy usage", "استهلاك الكهرباء"],
    "نام سناریو را وارد کنید و ۱ تا ۳۲ خروجی انتخاب کنید.": [
      "Enter a scene name and choose 1 to 32 outputs.",
      "أدخل اسمًا واختر من 1 إلى 32 مخرجًا.",
    ],
    "نتیجه نامشخص": ["Unconfirmed result", "نتيجة غير مؤكدة"],
    "نور و مصرف": ["Lighting and energy", "الإضاءة والطاقة"],
    "وای‌فای": ["Wi-Fi", "واي فاي"],
    "ورودی برق متصل است": ["Power supply connected", "مصدر الطاقة موصول"],
    "ورودی برق متصل نیست": [
      "Power supply disconnected",
      "مصدر الطاقة غير موصول",
    ],
    "دستگاه خانه": ["Home device", "جهاز المنزل"],
    "ولتاژ": ["Voltage", "الجهد"],
    "ویرایش زمان‌بندی": ["Edit schedule", "تعديل الجدول"],
    "ویرایش سناریو": ["Edit scene", "تعديل المشهد"],
    "پنجشنبه": ["Thursday", "الخميس"],
    "پیش‌نمایش رنگ": ["Color preview", "معاينة اللون"],
    "چهارشنبه": ["Wednesday", "الأربعاء"],
    "کد NFC دریافت شد.": ["NFC code received.", "تم استلام رمز NFC."],
    "گوشی را نزدیک برچسب NFC دستگاه نگه دارید…": [
      "Hold your phone near the device’s NFC tag…",
      "قرّب هاتفك من ملصق NFC على الجهاز…",
    ],
    "نام خروجی را وارد کنید.": ["Enter an output name.", "أدخل اسم المخرج."],
    "نام دستگاه را وارد کنید.": ["Enter a device name.", "أدخل اسم الجهاز."],
    "یکشنبه": ["Sunday", "الأحد"],
    "۱ · انتخاب خروجی‌ها": ["1 · Choose outputs", "1 · اختيار المخارج"],
    "۲ · تنظیم عملکرد": ["2 · Set actions", "2 · تعيين الإجراءات"],
    "۲٫۴ گیگاهرتز": ["2.4 GHz", "2.4 غيغاهرتز"],
    "۵ یا ۶ گیگاهرتز. سازگاری دستگاه را بررسی کنید.": [
      "5 or 6 GHz. Check whether your device supports it.",
      "٥ أو ٦ غيغاهرتز. تحقّق من أن جهازك يدعم هذا التردد.",
    ],
    "برای جست‌وجو، مجوز لازم را در تنظیمات گوشی فعال کنید.": [
      "Allow the required permission in your phone settings to search.",
      "امنح إذن البحث المطلوب في إعدادات الهاتف.",
    ],
    "وای‌فای و موقعیت مکانی را روشن کنید و دوباره جست‌وجو کنید.": [
      "Turn on Wi-Fi and location, then search again.",
      "شغّل واي فاي وخدمة الموقع، ثم ابحث مجددًا.",
    ],
    "بلوتوث گوشی را روشن کنید.": [
      "Turn on Bluetooth on your phone.",
      "شغّل البلوتوث على هاتفك.",
    ],
    "NFC در دسترس نیست. آن را روشن کنید یا کد QR را اسکن کنید.": [
      "NFC is unavailable. Turn it on or scan the QR code.",
      "ميزة NFC غير متاحة. فعّلها أو امسح رمز QR.",
    ],
    "تگ باید حاوی کد اتصال Matter باشد.": [
      "The tag must contain a Matter setup code.",
      "يجب أن تحتوي العلامة على رمز إعداد Matter.",
    ],
    "کد اتصال به دستگاه انتخاب‌شده تعلق ندارد. کد روی همان دستگاه را اسکن کنید.":
        [
          "This setup code belongs to a different device. Scan the code on the selected device.",
          "رمز الإعداد يخصّ جهازًا آخر. امسح الرمز على الجهاز المحدّد.",
        ],
    "جست‌وجو لغو شد.": ["Search cancelled.", "أُلغي البحث."],
  };
}

/// Explicitly localized product copy. User-entered names continue to use Text.
class AppText extends StatelessWidget {
  const AppText(
    this.data, {
    super.key,
    this.style,
    this.textAlign,
    this.textDirection,
    this.maxLines,
    this.overflow,
    this.softWrap,
    this.semanticsLabel,
    this.textScaler,
    this.strutStyle,
    this.textWidthBasis,
    this.textHeightBehavior,
  });
  final String data;
  final TextStyle? style;
  final TextAlign? textAlign;
  final TextDirection? textDirection;
  final int? maxLines;
  final TextOverflow? overflow;
  final bool? softWrap;
  final String? semanticsLabel;
  final TextScaler? textScaler;
  final StrutStyle? strutStyle;
  final TextWidthBasis? textWidthBasis;
  final TextHeightBehavior? textHeightBehavior;
  @override
  Widget build(BuildContext context) {
    final copy = ManisaCopy.of(context);
    return Text(
      copy.text(data),
      style: style,
      textAlign: textAlign,
      textDirection: textDirection,
      maxLines: maxLines,
      overflow: overflow,
      softWrap: softWrap,
      semanticsLabel: semanticsLabel == null
          ? null
          : copy.text(semanticsLabel!),
      textScaler: textScaler,
      strutStyle: strutStyle,
      textWidthBasis: textWidthBasis,
      textHeightBehavior: textHeightBehavior,
    );
  }
}

extension ManisaTranslation on BuildContext {
  String tr(String source) => ManisaCopy.of(this).text(source);
}
