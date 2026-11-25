# Keep ML Kit / Firebase ComponentRegistrar reflective constructors (full flavor only).
-keep class * implements com.google.firebase.components.ComponentRegistrar {
    public <init>();
}
-keep class com.google.mlkit.common.internal.** {
    public <init>();
}
