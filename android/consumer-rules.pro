# Applied automatically to apps that depend on this library.
#
# The UniFFI bindings use JNA direct mapping (Native.register + external funs),
# which binds by method name, plus Structure subclasses whose fields JNA reads
# reflectively (@Structure.FieldOrder).
-keep class com.florestad.** { *; }
-keep class com.sun.jna.** { *; }
-keep class * extends com.sun.jna.** { *; }
-keep class * implements com.sun.jna.** { *; }
-keepattributes *Annotation*
-dontwarn java.awt.**
