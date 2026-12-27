// BSD 3-Clause License. Copyright (c) 2026, Wanxiang IME contributors.
#import "WXRimeKeyMap.h"
#import <Carbon/Carbon.h>

const int WXShiftMask = 1 << 0;
const int WXLockMask = 1 << 1;
const int WXControlMask = 1 << 2;
const int WXAltMask = 1 << 3;
const int WXSuperMask = 1 << 26;
const int WXReleaseMask = 1 << 30;
const int WXKeycodeVoid = 0xffffff;

// X11 keysym constants (stable X11/keysymdef.h values).
enum {
    kXK_BackSpace = 0xff08, kXK_Tab = 0xff09, kXK_Return = 0xff0d, kXK_Escape = 0xff1b,
    kXK_space = 0x0020, kXK_Delete = 0xffff, kXK_Clear = 0xff0b, kXK_Help = 0xff62,
    kXK_Home = 0xff50, kXK_Left = 0xff51, kXK_Up = 0xff52, kXK_Right = 0xff53, kXK_Down = 0xff54,
    kXK_Page_Up = 0xff55, kXK_Page_Down = 0xff56, kXK_End = 0xff57,
    kXK_Shift_L = 0xffe1, kXK_Shift_R = 0xffe2, kXK_Control_L = 0xffe3, kXK_Control_R = 0xffe4,
    kXK_Caps_Lock = 0xffe5, kXK_Alt_L = 0xffe9, kXK_Alt_R = 0xffea, kXK_Super_L = 0xffeb,
    kXK_Super_R = 0xffec, kXK_Hyper_L = 0xffed,
    kXK_F1 = 0xffbe,
    kXK_KP_0 = 0xffb0, kXK_KP_Decimal = 0xffae, kXK_KP_Equal = 0xffbd,
    kXK_KP_Subtract = 0xffad, kXK_KP_Multiply = 0xffaa, kXK_KP_Divide = 0xffaf, kXK_KP_Enter = 0xff8d,
};

@implementation WXRimeKeyMap

+ (int)modifierMaskFromFlags:(NSEventModifierFlags)flags {
    int mask = 0;
    if (flags & NSEventModifierFlagCapsLock) mask |= WXLockMask;
    if (flags & NSEventModifierFlagShift) mask |= WXShiftMask;
    if (flags & NSEventModifierFlagControl) mask |= WXControlMask;
    if (flags & NSEventModifierFlagOption) mask |= WXAltMask;
    if (flags & NSEventModifierFlagCommand) mask |= WXSuperMask;
    return mask;
}

+ (BOOL)isModifierKeyCode:(uint16_t)keyCode {
    return [self modifierKeysymForKeyCode:keyCode] != 0;
}

+ (int)modifierKeysymForKeyCode:(uint16_t)keyCode {
    switch (keyCode) {
        case kVK_Shift: return kXK_Shift_L;
        case kVK_RightShift: return kXK_Shift_R;
        case kVK_CapsLock: return kXK_Caps_Lock;
        case kVK_Control: return kXK_Control_L;
        case kVK_RightControl: return kXK_Control_R;
        case kVK_Option: return kXK_Alt_L;
        case kVK_RightOption: return kXK_Alt_R;
        case kVK_Command: return kXK_Super_L;
        case kVK_RightCommand: return kXK_Super_R;
        case kVK_Function: return kXK_Hyper_L;
        default: return 0;
    }
}

+ (BOOL)modifierWasPressedForKeyCode:(uint16_t)keyCode newFlags:(NSEventModifierFlags)newFlags oldFlags:(NSEventModifierFlags)oldFlags {
    NSEventModifierFlags bit = 0;
    switch (keyCode) {
        case kVK_Shift: case kVK_RightShift: bit = NSEventModifierFlagShift; break;
        case kVK_CapsLock: bit = NSEventModifierFlagCapsLock; break;
        case kVK_Control: case kVK_RightControl: bit = NSEventModifierFlagControl; break;
        case kVK_Option: case kVK_RightOption: bit = NSEventModifierFlagOption; break;
        case kVK_Command: case kVK_RightCommand: bit = NSEventModifierFlagCommand; break;
        default: return NO;
    }
    return (newFlags & bit) != 0 && (oldFlags & bit) == 0;
}

+ (int)rimeKeysymForEvent:(NSEvent *)event {
    return [self rimeKeysymForKeyCode:event.keyCode
                         characters:event.characters
       charactersIgnoringModifiers:event.charactersIgnoringModifiers];
}

+ (int)rimeKeysymForKeyCode:(uint16_t)keyCode characters:(NSString *)characters charactersIgnoringModifiers:(NSString *)ignoringModifiers {
    switch (keyCode) {
        case kVK_Delete: return kXK_BackSpace;
        case kVK_ForwardDelete: return kXK_Delete;
        case kVK_Escape: return kXK_Escape;
        case kVK_Return: return kXK_Return;
        case kVK_ANSI_KeypadEnter: return kXK_KP_Enter;
        case kVK_Tab: return kXK_Tab;
        case kVK_Space: return kXK_space;
        case kVK_UpArrow: return kXK_Up;
        case kVK_DownArrow: return kXK_Down;
        case kVK_LeftArrow: return kXK_Left;
        case kVK_RightArrow: return kXK_Right;
        case kVK_PageUp: return kXK_Page_Up;
        case kVK_PageDown: return kXK_Page_Down;
        case kVK_Home: return kXK_Home;
        case kVK_End: return kXK_End;
        case kVK_Help: return kXK_Help;
        case kVK_F1: case kVK_F2: case kVK_F3: case kVK_F4: case kVK_F5: case kVK_F6:
        case kVK_F7: case kVK_F8: case kVK_F9: case kVK_F10: case kVK_F11: case kVK_F12:
            return [self functionKeySymForKeyCode:keyCode];
        case kVK_ANSI_Keypad0: return kXK_KP_0 + 0;
        case kVK_ANSI_Keypad1: return kXK_KP_0 + 1;
        case kVK_ANSI_Keypad2: return kXK_KP_0 + 2;
        case kVK_ANSI_Keypad3: return kXK_KP_0 + 3;
        case kVK_ANSI_Keypad4: return kXK_KP_0 + 4;
        case kVK_ANSI_Keypad5: return kXK_KP_0 + 5;
        case kVK_ANSI_Keypad6: return kXK_KP_0 + 6;
        case kVK_ANSI_Keypad7: return kXK_KP_0 + 7;
        case kVK_ANSI_Keypad8: return kXK_KP_0 + 8;
        case kVK_ANSI_Keypad9: return kXK_KP_0 + 9;
        case kVK_ANSI_KeypadClear: return kXK_Clear;
        case kVK_ANSI_KeypadDecimal: return kXK_KP_Decimal;
        case kVK_ANSI_KeypadEquals: return kXK_KP_Equal;
        case kVK_ANSI_KeypadMinus: return kXK_KP_Subtract;
        case kVK_ANSI_KeypadMultiply: return kXK_KP_Multiply;
        case kVK_ANSI_KeypadPlus: return kXK_KP_0; // '+' = 0x2b below
        case kVK_ANSI_KeypadDivide: return kXK_KP_Divide;
        default: break;
    }
    if (keyCode == kVK_ANSI_KeypadPlus) return 0x2b;

    int keysym = [self modifierKeysymForKeyCode:keyCode];
    if (keysym) return keysym;

    NSString *preferred = (ignoringModifiers.length == 1) ? ignoringModifiers : characters;
    // Use characters (with Shift applied) for punctuation and letters when ASCII and no Option/Control.
    if (characters.length > 0) {
        unichar c = [characters characterAtIndex:0];
        if (c >= 0x20 && c <= 0x7e) return c;
    }
    if (preferred.length > 0) {
        unichar c = [preferred characterAtIndex:0];
        if (c >= 0x20 && c <= 0x7e) return c;
    }
    return WXKeycodeVoid;
}

+ (int)functionKeySymForKeyCode:(uint16_t)keyCode {
    switch (keyCode) {
        case kVK_F1: return kXK_F1 + 0;
        case kVK_F2: return kXK_F1 + 1;
        case kVK_F3: return kXK_F1 + 2;
        case kVK_F4: return kXK_F1 + 3;
        case kVK_F5: return kXK_F1 + 4;
        case kVK_F6: return kXK_F1 + 5;
        case kVK_F7: return kXK_F1 + 6;
        case kVK_F8: return kXK_F1 + 7;
        case kVK_F9: return kXK_F1 + 8;
        case kVK_F10: return kXK_F1 + 9;
        case kVK_F11: return kXK_F1 + 10;
        case kVK_F12: return kXK_F1 + 11;
        default: return WXKeycodeVoid;
    }
}

@end
