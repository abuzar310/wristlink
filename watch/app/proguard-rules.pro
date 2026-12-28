# Nordic BLE library
-keep class no.nordicsemi.android.ble.** { *; }

# WristLink ANCS models
-keep class com.abuzar.wristlink.ancs.** { *; }

# Health Services talks in protobuf messages, whose fields are looked up by name at run time
-keepclassmembers class * extends **.GeneratedMessageLite { <fields>; }
