# KeyMaster - Phase 8 (ID Guard) and Phase 9 (Smart Share Shield)
#
# The text-reading plugin (google_mlkit_text_recognition) knows about reading
# Chinese, Devanagari, Japanese and Korean text. Those language packs are not
# installed in KeyMaster (it reads Latin text, which covers English and Malay),
# so the release build (R8) would stop with "Missing class ...". These lines
# tell it that the missing classes are fine.
-dontwarn com.google.mlkit.vision.text.chinese.ChineseTextRecognizerOptions$Builder
-dontwarn com.google.mlkit.vision.text.chinese.ChineseTextRecognizerOptions
-dontwarn com.google.mlkit.vision.text.devanagari.DevanagariTextRecognizerOptions$Builder
-dontwarn com.google.mlkit.vision.text.devanagari.DevanagariTextRecognizerOptions
-dontwarn com.google.mlkit.vision.text.japanese.JapaneseTextRecognizerOptions$Builder
-dontwarn com.google.mlkit.vision.text.japanese.JapaneseTextRecognizerOptions
-dontwarn com.google.mlkit.vision.text.korean.KoreanTextRecognizerOptions$Builder
-dontwarn com.google.mlkit.vision.text.korean.KoreanTextRecognizerOptions

# The text reader starts up by name (ML Kit finds its parts by reflection), so
# the release build must not remove or rename them. Without these lines a
# release build can fail at run time with every photo "unreadable" while the
# debug build works.
-keep class com.google.mlkit.** { *; }
-keep class com.google.android.gms.internal.mlkit_** { *; }
-keep class com.google_mlkit_commons.** { *; }
-keep class com.google_mlkit_text_recognition.** { *; }
-keep class com.google_mlkit_face_detection.** { *; }
