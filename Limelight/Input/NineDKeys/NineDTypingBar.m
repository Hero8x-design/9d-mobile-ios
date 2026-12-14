//
//  NineDTypingBar.m
//  Moonlight
//
//  9D Mobile: bar above the stream's on-screen keyboard that shows the typed text.
//

#import "NineDTypingBar.h"

#if TARGET_OS_IOS

#import "NineDKeyDefaults.h"

// Height of the text bar (the toolbar below keeps its own height)
static const CGFloat kNineDTypingBarHeight = 40.0;
// Side margin of the text (plus the safe area on phones with a notch)
static const CGFloat kNineDTypingBarMargin = 12.0;
// Older text is dropped (the label only shows the end anyway)
static const NSUInteger kNineDTypingBarMaxLength = 500;

@implementation NineDTypingBar {
    UIView *_textBar;
    UILabel *_label;
    UIView *_toolbar;
    CGFloat _toolbarHeight;
    NSMutableString *_text;
}

- (instancetype)initWithWidth:(CGFloat)width toolbar:(UIView *)toolbar {
    CGFloat toolbarHeight = toolbar != nil ? toolbar.frame.size.height : 0;
    self = [super initWithFrame:CGRectMake(0, 0, width, kNineDTypingBarHeight + toolbarHeight)];
    if (self) {
        _text = [NSMutableString string];
        _toolbarHeight = toolbarHeight;
        self.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        self.backgroundColor = [UIColor clearColor];

        _textBar = [[UIView alloc] initWithFrame:CGRectMake(0, 0, width, kNineDTypingBarHeight)];
        _textBar.userInteractionEnabled = NO;
        _textBar.backgroundColor = NineDColor(NINED_RGB_BG, 0.8);
        [self addSubview:_textBar];

        _label = [[UILabel alloc] initWithFrame:CGRectZero];
        _label.font = [UIFont systemFontOfSize:18 weight:UIFontWeightMedium];
        _label.numberOfLines = 1;
        // Long text: the end (what was typed last) stays in view
        _label.lineBreakMode = NSLineBreakByTruncatingHead;
        _label.textAlignment = NSTextAlignmentNatural;
        [_textBar addSubview:_label];

        if (toolbar != nil) {
            _toolbar = toolbar;
            toolbar.frame = CGRectMake(0, kNineDTypingBarHeight, width, toolbarHeight);
            [self addSubview:toolbar];
        }

        [self updateLabel];
        [self setNeedsLayout];
    }
    return self;
}

// The keyboard sizes its accessory with Auto Layout: text bar + toolbar
- (CGSize)intrinsicContentSize {
    return CGSizeMake(UIViewNoIntrinsicMetric, kNineDTypingBarHeight + _toolbarHeight);
}

- (void)layoutSubviews {
    [super layoutSubviews];

    CGFloat width = self.bounds.size.width;
    CGFloat textHeight = MAX(self.bounds.size.height - _toolbarHeight, 0);
    _textBar.frame = CGRectMake(0, 0, width, textHeight);

    UIEdgeInsets safe = self.safeAreaInsets;
    CGFloat left = kNineDTypingBarMargin + safe.left;
    CGFloat right = kNineDTypingBarMargin + safe.right;
    _label.frame = CGRectMake(left, 0, MAX(width - left - right, 0), textHeight);

    if (_toolbar != nil) {
        _toolbar.frame = CGRectMake(0, textHeight, width, _toolbarHeight);
    }
}

- (void)safeAreaInsetsDidChange {
    [super safeAreaInsetsDidChange];
    [self setNeedsLayout];
}

- (void)updateLabel {
    if (_text.length > 0) {
        _label.text = _text;
        _label.textColor = NineDColor(NINED_RGB_TEXT, 1.0);
    }
    else {
        // Dim hint while nothing is typed
        _label.text = NineDText(@"nd_typing_hint");
        _label.textColor = NineDColor(NINED_RGB_TEXT, 0.45);
    }
}

- (NSString *)typedText {
    return [_text copy];
}

- (void)appendText:(NSString *)text {
    if (text.length == 0) {
        return;
    }
    // A pasted tab or line break would only break the one-line bar
    NSString *shown = [[text componentsSeparatedByCharactersInSet:[NSCharacterSet controlCharacterSet]]
                       componentsJoinedByString:@" "];
    [_text appendString:shown];

    if (_text.length > kNineDTypingBarMaxLength) {
        // Drop the oldest text without cutting a character in half
        NSUInteger cut = _text.length - kNineDTypingBarMaxLength;
        NSRange first = [_text rangeOfComposedCharacterSequenceAtIndex:cut];
        [_text deleteCharactersInRange:NSMakeRange(0, first.location)];
    }
    [self updateLabel];
}

- (void)deleteBackward {
    if (_text.length == 0) {
        return;
    }
    NSRange last = [_text rangeOfComposedCharacterSequenceAtIndex:_text.length - 1];
    [_text deleteCharactersInRange:last];
    [self updateLabel];
}

- (void)clear {
    if (_text.length == 0) {
        return;
    }
    [_text setString:@""];
    [self updateLabel];
}

@end

#endif
