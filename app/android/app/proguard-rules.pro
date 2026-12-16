# ML Kit text recognition: the plugin references every script's recognizer,
# but the app bundles only the Latin one (#39). Without these, R8 fails the
# release build on the missing optional classes.
-dontwarn com.google.mlkit.vision.text.chinese.**
-dontwarn com.google.mlkit.vision.text.devanagari.**
-dontwarn com.google.mlkit.vision.text.japanese.**
-dontwarn com.google.mlkit.vision.text.korean.**
