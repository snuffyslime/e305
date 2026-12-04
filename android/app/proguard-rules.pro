# Keep RoomDatabase generated implementations (WorkManager instantiates
# androidx.work.impl.WorkDatabase_Impl reflectively at app startup under R8 full mode).
-keep class * extends androidx.room.RoomDatabase {
    public <init>();
}
-keep class androidx.work.impl.WorkDatabase_Impl {
    public <init>();
}

# Keep WorkManager Worker subclasses and their reflective constructors.
-keep class * extends androidx.work.ListenableWorker {
    public <init>(android.content.Context, androidx.work.WorkerParameters);
}
-keep class org.snuffyslime.e305.TagSyncWorker {
    public <init>(android.content.Context, androidx.work.WorkerParameters);
}
-keep class org.snuffyslime.e305.FollowedTagsSyncWorker {
    public <init>(android.content.Context, androidx.work.WorkerParameters);
}

# Keep ONNX Runtime JNI classes for local HuggingFace e621 tagger models.
-keep class ai.onnxruntime.** { *; }
-dontwarn ai.onnxruntime.**

# Keep ML Kit / Firebase ComponentRegistrar reflective constructors.
-keep class * implements com.google.firebase.components.ComponentRegistrar {
    public <init>();
}
-keep class com.google.mlkit.common.internal.** {
    public <init>();
}
