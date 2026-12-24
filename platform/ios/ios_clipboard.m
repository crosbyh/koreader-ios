/* Native paste support and keyboard control for text fields.

   SDL receives iOS keyboard input through a hidden SDLUITextField, which
   refuses the paste: action. That disables Cmd+V and every system paste
   control, and the iPhone keyboard has no paste key of its own. Rather than
   patching SDL, extend that class at launch:
   - allow paste:, delivering the text as one SDL_EVENT_TEXT_INPUT, which
     KOReader's focused InputText inserts as is (line breaks included);
   - show a bar above the keyboard with a Paste button and a button to hide
     the keyboard, which has no such key on iPhone.

   Also tracks how much of the canvas the keyboard covers, so that dialogs can
   stay clear of it (see frontend/device/sdl/ios_keyboard.lua).
*/

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>

#include <SDL3/SDL.h>

/* Reached from Lua through dlsym only, see ios_filepicker.m. */
#define KO_FFI_EXPORT __attribute__((visibility("default"), used))

static int g_keyboard_overlap = 0;

/* Height in pixels of the part of KOReader's canvas (the window minus the safe
 * area) that lies behind the docked keyboard, our bar included. */
KO_FFI_EXPORT int ko_ios_get_keyboard_overlap_pixels(void) {
    return g_keyboard_overlap;
}

static void ko_track_keyboard(void) {
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    [center addObserverForName:UIKeyboardWillChangeFrameNotification
                        object:nil
                         queue:nil
                    usingBlock:^(NSNotification *note) {
        UIWindow *win = nil;
        for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
            if (![scene isKindOfClass:[UIWindowScene class]]) continue;
            for (UIWindow *w in ((UIWindowScene *)scene).windows) {
                if (w.isKeyWindow) win = w;
            }
        }
        if (!win) return;
        CGRect kb = [note.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue];
        kb = [win convertRect:kb fromCoordinateSpace:win.screen.coordinateSpace];
        CGFloat bottom = CGRectGetMaxY(win.bounds);
        CGFloat covered = 0;
        /* A floating iPad keyboard doesn't reach the bottom: ignore it. */
        if (!CGRectIsEmpty(kb) && CGRectGetMaxY(kb) >= bottom - 1) {
            covered = bottom - CGRectGetMinY(kb) - win.safeAreaInsets.bottom;
        }
        g_keyboard_overlap = (int)ceil(MAX(covered, 0) * win.screen.nativeScale);
    }];
    [center addObserverForName:UIKeyboardWillHideNotification
                        object:nil
                         queue:nil
                    usingBlock:^(NSNotification *note) {
        g_keyboard_overlap = 0;
    }];
}

static void ko_paste(void) {
    char *text = SDL_GetClipboardText();
    if (!text || !*text) {
        SDL_free(text);
        return;
    }
    SDL_Event event;
    SDL_zero(event);
    event.type = SDL_EVENT_TEXT_INPUT;
    event.text.windowID = SDL_GetWindowID(SDL_GetKeyboardFocus());
    event.text.text = text;
    SDL_PushEvent(&event);
    /* The queued event only borrows the string; Lua copies it when it polls
     * the event, on this same thread. Free it well after that. */
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 30 * NSEC_PER_SEC),
                   dispatch_get_main_queue(), ^{ SDL_free(text); });
}

@interface KOKeyboardBarTarget : NSObject
@end

@implementation KOKeyboardBarTarget
- (void)pasteTapped:(id)sender {
    ko_paste();
}
- (void)hideTapped:(id)sender {
    SDL_StopTextInput(SDL_GetKeyboardFocus());
}
@end

static UIView *ko_keyboard_bar(void) {
    static KOKeyboardBarTarget *target = nil; /* bar items don't retain targets */
    static UIToolbar *bar = nil;
    if (!bar) {
        target = [KOKeyboardBarTarget new];
        bar = [[UIToolbar alloc] initWithFrame:CGRectMake(0, 0, 320, 44)];
        bar.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        UIBarButtonItem *space = [[UIBarButtonItem alloc]
            initWithBarButtonSystemItem:UIBarButtonSystemItemFlexibleSpace
                                 target:nil
                                 action:nil];
        UIBarButtonItem *paste = [[UIBarButtonItem alloc]
            initWithTitle:@"Paste"
                    style:UIBarButtonItemStylePlain
                   target:target
                   action:@selector(pasteTapped:)];
        UIBarButtonItem *hide = [[UIBarButtonItem alloc]
            initWithImage:[UIImage systemImageNamed:@"keyboard.chevron.compact.down"]
                    style:UIBarButtonItemStylePlain
                   target:target
                   action:@selector(hideTapped:)];
        hide.accessibilityLabel = @"Hide keyboard";
        bar.items = @[ paste, space, hide ];
    }
    return bar;
}

__attribute__((constructor)) static void ko_install_text_field_support(void) {
    ko_track_keyboard();

    Class cls = NSClassFromString(@"SDLUITextField");
    if (!cls) {
        NSLog(@"KOReader: SDLUITextField not found, native paste is unavailable");
        return;
    }

    SEL can_perform = @selector(canPerformAction:withSender:);
    Class super_cls = class_getSuperclass(cls);
    BOOL (*super_can_perform)(id, SEL, SEL, id) =
        (BOOL (*)(id, SEL, SEL, id))class_getMethodImplementation(super_cls, can_perform);
    class_replaceMethod(cls, can_perform,
        imp_implementationWithBlock(^BOOL(id self, SEL action, id sender) {
            if (action == @selector(paste:)) {
                return UIPasteboard.generalPasteboard.hasStrings;
            }
            return super_can_perform(self, can_perform, action, sender);
        }),
        method_getTypeEncoding(class_getInstanceMethod(super_cls, can_perform)));

    class_replaceMethod(cls, @selector(paste:),
        imp_implementationWithBlock(^(id self, id sender) { ko_paste(); }), "v@:@");

    class_replaceMethod(cls, @selector(inputAccessoryView),
        imp_implementationWithBlock(^UIView *(id self) { return ko_keyboard_bar(); }), "@@:");
}
