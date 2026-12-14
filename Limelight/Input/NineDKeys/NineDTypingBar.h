//
//  NineDTypingBar.h
//  Moonlight
//
//  9D Mobile: input accessory of the stream's on-screen keyboard. A dark bar right
//  above the keyboard shows the text typed so far (display only: the keys are sent to
//  the PC exactly as before), with the given toolbar (Esc, Tab, Ctrl...) below it.
//  Main thread only.
//

#import <UIKit/UIKit.h>

#if TARGET_OS_IOS

@interface NineDTypingBar : UIView

// toolbar keeps its height and goes under the text bar (nil = text bar only)
- (instancetype)initWithWidth:(CGFloat)width toolbar:(UIView *)toolbar;

// The text shown (at most the last 500 characters)
@property (nonatomic, readonly, copy) NSString *typedText;

// Typed text, appended at the end (control characters are shown as spaces)
- (void)appendText:(NSString *)text;
// Backspace: removes the last character (a whole emoji / accented letter)
- (void)deleteBackward;
// After Enter, or when the keyboard closes
- (void)clear;

@end

#endif
