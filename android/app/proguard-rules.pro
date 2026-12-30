# R8 (release builds) stops on references to ML Kit text recognisers for other scripts.
# The google_mlkit_text_recognition plugin mentions the Chinese, Devanagari, Japanese and Korean
# recognisers, but this app only depends on the Latin model (the other scripts need separate
# artifacts), and the plugin never calls them for Latin text. So the warnings are safe to suppress.
# This is the exact list R8 reported. If non-Latin scanning is ever added, remove these lines
# and add the matching ML Kit dependencies instead.
-dontwarn com.google.mlkit.vision.text.chinese.ChineseTextRecognizerOptions$Builder
-dontwarn com.google.mlkit.vision.text.chinese.ChineseTextRecognizerOptions
-dontwarn com.google.mlkit.vision.text.devanagari.DevanagariTextRecognizerOptions$Builder
-dontwarn com.google.mlkit.vision.text.devanagari.DevanagariTextRecognizerOptions
-dontwarn com.google.mlkit.vision.text.japanese.JapaneseTextRecognizerOptions$Builder
-dontwarn com.google.mlkit.vision.text.japanese.JapaneseTextRecognizerOptions
-dontwarn com.google.mlkit.vision.text.korean.KoreanTextRecognizerOptions$Builder
-dontwarn com.google.mlkit.vision.text.korean.KoreanTextRecognizerOptions
