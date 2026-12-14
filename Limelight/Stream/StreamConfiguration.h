//
//  StreamConfiguration.h
//  Moonlight
//
//  Created by Diego Waxemberg on 10/20/14.
//  Copyright (c) 2014 Moonlight Stream. All rights reserved.
//

@interface StreamConfiguration : NSObject

@property NSString* host;
@property unsigned short httpsPort;
@property NSString* appVersion;
@property NSString* gfeVersion;
@property NSString* appID;
@property NSString* appName;
@property NSString* rtspSessionUrl;
@property int serverCodecModeSupport;
@property int width;
@property int height;
@property int frameRate;
@property int bitRate;
@property int riKeyId;
@property NSData* riKey;
@property int gamepadMask;
@property BOOL optimizeGameSettings;
@property BOOL playAudioOnPC;
@property BOOL swapABXYButtons;
@property int audioConfiguration;
@property int supportedVideoFormats;
@property BOOL multiController;
@property BOOL useFramePacing;
@property NSData* serverCert;

// 9D Mobile: round(1000 * long / short) of the phone screen, sent to Sunshine in
// the high bits of gcmap so the 9D host can size the game to fill the screen.
// 0 = not sent (fill mode off, or an NVIDIA GameStream host).
// In an exact game frame: round(1000 * width / height) of the frame.
@property int clientAspectMilli;

// 9D Mobile game frame (MOBILE-FRAME.md): "fit", "WxH", or nil when the frame of a
// resumed session is unknown. Stored for the PC once a launch succeeds.
@property NSString* nineDFrame;
// uuid of the PC (key of the stored frame)
@property NSString* nineDPcUuid;
// Exact frame: the stream is exactly the game frame and gcmap carries bit 31
@property BOOL nineDExactFrame;
// Show the whole video at its own shape (black bars), never cropped or stretched:
// exact frames and resumed sessions whose frame is unknown
@property BOOL nineDWholeFrame;
// How the UI started this stream (the cached "running app" of the PC can be stale, so
// StreamManager checks again against the PC's fresh state):
// - nineDFromPicker: nineDFrame was just chosen in the picker for a fresh launch. If the
//   game turns out to be running already, the session keeps its own frame: shown whole
//   unless both are "fit".
// - nineDResume: back into a running session (no picker). If the game turns out not to
//   be running, nothing is launched blind: the UI is sent back to the picker.
@property BOOL nineDFromPicker;
@property BOOL nineDResume;

@end
