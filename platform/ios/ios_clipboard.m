/* Native paste support for text fields.

   SDL receives iOS keyboard input through a hidden SDLUITextField, which
   refuses the paste: action. That disables Cmd+V and every system paste
   control, and the iPhone keyboard has no paste key of its own. Rather than
   patching SDL, extend that class at launch:
   - allow paste:, delivering the text as one SDL_EVENT_TEXT_INPUT, which
     KOReader's focused InputText inserts as is (line breaks included);
   - show a bar with a Paste button above the keyboard.
*/

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>

#include <SDL3/SDL.h>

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

@interface KOPasteTarget : NSObject
@end

@implementation KOPasteTarget
- (void)pasteTapped:(id)sender {
    ko_paste();
}
@end

static UIView *ko_paste_bar(void) {
    static KOPasteTarget *target = nil; /* bar items don't retain targets */
    static UIToolbar *bar = nil;
    if (!bar) {
        target = [KOPasteTarget new];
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
        bar.items = @[ space, paste ];
    }
    return bar;
}

__attribute__((constructor)) static void ko_install_paste_support(void) {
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
        imp_implementationWithBlock(^UIView *(id self) { return ko_paste_bar(); }), "@@:");
}
