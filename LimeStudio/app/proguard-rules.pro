# Add project specific ProGuard rules here.
# By default, the flags in this file are appended to flags specified
# in C:\Users\Art Hung\AppData\Local\Android\sdk/tools/proguard/proguard-android.txt
# You can edit the include path and order by changing the proguardFiles
# directive in build.gradle.
#
# For more details, see
#   http://developer.android.com/guide/developing/tools/proguard.html

# Add any project specific keep options here:

# If your project uses WebView with JS, uncomment the following
# and specify the fully qualified class name to the JavaScript interface
# class:
#-keepclassmembers class fqcn.of.javascript.interface.for.webview {
#   public *;
#}
-keepattributes InnerClasses

# Keep source/line info so Play Console can de-obfuscate crash & ANR stacks.
-keepattributes SourceFile,LineNumberTable
-renamesourcefileattribute SourceFile

# --- Custom Views inflated from layout XML (referenced by FQCN) ---
# R8 cannot see XML references; keep the (Context, AttributeSet) constructors.
-keep public class org.limeime.candidate.** { public <init>(android.content.Context, android.util.AttributeSet); }
-keep public class org.limeime.keyboard.** { public <init>(android.content.Context, android.util.AttributeSet); }

# --- Custom Preference inflated from preferences XML ---
-keep public class org.limeime.ui.view.SegmentedHanPreference {
    public <init>(android.content.Context, android.util.AttributeSet);
    public <init>(android.content.Context, android.util.AttributeSet, int);
}

# --- In-app billing AIDL ---
-keep class com.android.vending.billing.** { *; }

# --- Generic View constructor safety net (any other XML-inflated views) ---
-keepclassmembers class * extends android.view.View {
    public <init>(android.content.Context);
    public <init>(android.content.Context, android.util.AttributeSet);
    public <init>(android.content.Context, android.util.AttributeSet, int);
}

# --- lime-core: lime_core_jni.c finds these methods by their names ---
-keepclasseswithmembernames,includedescriptorclasses class org.limeime.core.LimeCore { native <methods>; }
-keepclasseswithmembernames,includedescriptorclasses class org.limeime.core.LimeLd { native <methods>; }
-keepclasseswithmembernames,includedescriptorclasses class org.limeime.core.LimeLearn { native <methods>; }
-keepclasseswithmembernames,includedescriptorclasses class org.limeime.core.LimeText { native <methods>; }
-keepclasseswithmembernames,includedescriptorclasses class org.limeime.core.LimeNext { native <methods>; }
-keepclasseswithmembernames,includedescriptorclasses class org.limeime.core.LimePairs { native <methods>; }
-keepclasseswithmembernames,includedescriptorclasses class org.limeime.core.LimePhrases { native <methods>; }
-keepclasseswithmembernames,includedescriptorclasses class org.limeime.core.LimeEmoji { native <methods>; }
-keepclasseswithmembernames,includedescriptorclasses class org.limeime.core.LimeScores { native <methods>; }
-keepclassmembers class org.limeime.core.LimeCore$Call {
    boolean progress(int, long, long);
    void line(int, int, byte[], long, long, long, byte[]);
}

# --- The SQLite of lime-core: lime_sqlite_jni.c finds these classes, methods and fields by their names ---
-keepclasseswithmembernames,includedescriptorclasses class org.sqlite.database.sqlite.SQLiteConnection { native <methods>; }
-keepclasseswithmembernames,includedescriptorclasses class org.sqlite.database.sqlite.SQLiteWindow { native <methods>; }
-keep class org.sqlite.database.sqlite.SQLiteWindow {
    byte[] mTypes;
    long[] mValues;
    byte[] mBytes;
    int mRows;
    int mColumns;
}
-keep class org.sqlite.database.sqlite.*Exception { <init>(java.lang.String); }

# --- lime-core keeps reading the mapped emoji.bin through this buffer, which Java only writes (#463) ---
-keepclassmembers class org.limeime.core.LimeEmoji { private final java.nio.ByteBuffer data; }
