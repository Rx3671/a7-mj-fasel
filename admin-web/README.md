# لوحة إدارة الأجهزة — A7

صفحة ويب واحدة تعرض كل الأجهزة المسجّلة، ولكل جهاز زر **السماح بحساب جديد**
يفتح القفل المحلي بعد حذف حساب المستخدم من Firebase.

## ما تفعله

1. تُسجّل الدخول بحساب Google الإداري.
2. تقرأ مجموعة `devices` من Firestore (تتحدث تلقائياً).
3. زر «السماح بحساب جديد» يضع `allowNewAccount: true` على مستند الجهاز.
4. التطبيق يقرأ العلم عند أول تسجيل دخول، يخزّنه محلياً، ويستهلكه عند محاولة
   إنشاء حساب جديد: يمسح القفل والبيانات ويسمح بالحساب.

## الإعداد المطلوب مرة واحدة

### 1. أضف تطبيق ويب في Firebase

Firebase Console → ⚙ Project settings → **Your apps** → أيقونة `</>` → أضف تطبيق
ويب → انسخ كائن `firebaseConfig` → الصقه في
[firebase-config.js](firebase-config.js) بدل القيم النائبة.

**مهم**: قيمة `appId` الحالية نائبة (`REPLACE_WITH_WEB_APP_ID`). بدون تطبيق ويب
حقيقي يفشل الدخول بـGoogle.

### 2. فعّل الدخول بـGoogle للويب

Authentication → **Sign-in method** → Google → Enable.

### 3. أضف نطاقات الاستضافة للنطاقات المصرّح بها

Authentication → **Settings** → **Authorized domains** → أضف:

```
mj-a7-fasel.web.app
duomatch-bb--ai.firebaseapp.com
```

بدونها يرفض المتصفح نافذة Google بـ`auth/unauthorized-domain`.

### 4. انشر قواعد Firestore

القواعد في [../firestore.rules](../firestore.rules) تضم مجموعة `devices`.
انسخها في Firebase Console → Firestore → **Rules** → Publish.

## النشر

```bash
npm install -g firebase-tools
firebase login
firebase deploy --only hosting:mj-a7-fasel
firebase deploy --only firestore:rules
```

الإعدادات جاهزة في [../firebase.json](../firebase.json)
و[../.firebaserc](../.firebaserc) — لا حاجة لـ`firebase init`.

## التحقق من التحديثات داخل التطبيق (version.json)

ملف [version.json](version.json) هو مصدر إصدارات التطبيق: يقرؤه التطبيق من
`https://mj-a7-fasel.web.app/version.json` عند فتح التطبيق وعند العودة إليه
(مرة كل 6 ساعات كحد أقصى)، ومن زر «التحقق من التحديثات» في الإعدادات.

الحقول:

| الحقل | المعنى |
|---|---|
| `version` | اسم الإصدار الظاهر للمستخدم، مثل `1.0.2` |
| `build` | رقم البناء (من `pubspec.yaml` بعد `+`). الرقم الأكبر من بناء التطبيق المثبت يعني «يتوفر تحديث» |
| `notes` | ملاحظات الإصدار المعروضة في نافذة التحديث |

لإطلاق تحديث: ارفع `version` و`build` في `version.json` ثم انشر الاستضافة
فقط — سينبّه التطبيق تلقائياً كل مستخدم نسخته أقدم، مرة واحدة لكل بناء.
زر «تحديث الآن» في نافذة التنبيه يفتح الموقع نفسه
(`https://mj-a7-fasel.web.app/`) في المتصفح — لا رابط تحميل منفصل.
Firebase Hosting يخدم الملف مباشرة (الملفات الثابتة تسبق قاعدة إعادة الكتابة
إلى `index.html`)، وقاعدة الرؤوس في `firebase.json` تجعل `*.json` بلا تخزين
مؤقت كي يصل التحديث فوراً.

## التحقق

| | |
|---|---|
| الصفحة تفتح | `https://mj-a7-fasel.web.app` |
| الدخول يعمل | نافذة Google تُفتح وتعود بجلسة |
| القائمة تظهر | بعد أول تسجيل دخول من التطبيق |
| الزر يعمل | الحالة تصبح «مسموح بإنشاء حساب» |
| ملف النسخة يصل | `https://mj-a7-fasel.web.app/version.json` يرجع JSON |

## ملاحظات

- النشر يتم من هذا الجهاز عبر `tools\firebase.cmd` (مثبّت في `%TEMP%\fbcli`).
- **لا يوجد تطبيق ويب مسجَّل بعد** في مشروع `duomatch-bb--ai` — هذه أول خطوة.
- جهاز لم يسجّل دخولاً بعد لا يظهر في القائمة؛ الصف يُكتب بعد نجاح الدخول
  (`publishDevice` في `cloud_account.dart`).
- الزر يفتح القفل **لمرة واحدة**: التطبيق يستهلك العلم ثم يمسحه، فلا يبقى الجهاز
  مفتوحاً للأبد.
