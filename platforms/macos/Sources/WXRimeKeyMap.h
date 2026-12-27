// BSD 3-Clause License. Copyright (c) 2026, Wanxiang IME contributors.
#import <AppKit/AppKit.h>

NS_ASSUME_NONNULL_BEGIN

// Rime modifier masks match librime-evo src/rime/key_table.h (Enum RimeModifier).
FOUNDATION_EXPORT const int WXShiftMask;    // 1 << 0
FOUNDATION_EXPORT const int WXLockMask;     // 1 << 1
FOUNDATION_EXPORT const int WXControlMask;  // 1 << 2
FOUNDATION_EXPORT const int WXAltMask;      // 1 << 3
FOUNDATION_EXPORT const int WXSuperMask;    // 1 << 26 (ibus-style super, not X11 Mod4)
FOUNDATION_EXPORT const int WXReleaseMask;  // 1 << 30
FOUNDATION_EXPORT const int WXKeycodeVoid;  // XK_VoidSymbol = 0xffffff

@interface WXRimeKeyMap : NSObject

+ (int)modifierMaskFromFlags:(NSEventModifierFlags)flags;
+ (int)modifierKeysymForKeyCode:(uint16_t)keyCode; // returns 0 when not a modifier key
+ (BOOL)isModifierKeyCode:(uint16_t)keyCode;
+ (BOOL)modifierWasPressedForKeyCode:(uint16_t)keyCode newFlags:(NSEventModifierFlags)newFlags oldFlags:(NSEventModifierFlags)oldFlags;

// Convert an NSEvent keyDown into a Rime keysym; returns WXKeycodeVoid if unknown.
+ (int)rimeKeysymForEvent:(NSEvent *)event;
+ (int)rimeKeysymForKeyCode:(uint16_t)keyCode characters:(NSString *)characters charactersIgnoringModifiers:(NSString *)ignoringModifiers;

@end

NS_ASSUME_NONNULL_END
