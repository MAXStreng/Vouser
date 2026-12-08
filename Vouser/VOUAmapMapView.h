#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface VOUAmapMapView : UIView

@property (nonatomic, copy, nullable) void (^onSelection)(NSString *identifier);

+ (BOOL)hasSDK;
- (BOOL)activateWithKey:(NSString *)key worldwide:(BOOL)worldwide NS_SWIFT_NAME(activate(key:worldwide:));
- (void)setCameraLatitude:(double)latitude
                longitude:(double)longitude
             latitudeSpan:(double)latitudeSpan
            longitudeSpan:(double)longitudeSpan
    NS_SWIFT_NAME(setCamera(latitude:longitude:latitudeSpan:longitudeSpan:));
- (void)updatePins:(NSArray<NSDictionary<NSString *, id> *> *)pins
             route:(NSArray<NSArray<NSNumber *> *> *)route
          selected:(nullable NSString *)selected
    NS_SWIFT_NAME(update(pins:route:selected:));

@end

NS_ASSUME_NONNULL_END
