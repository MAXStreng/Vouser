#import "VOUAmapMapView.h"
#include <stdlib.h>

#if __has_include(<MAMapKit/MAMapKit.h>) && __has_include(<AMapFoundationKit/AMapFoundationKit.h>)
#import <AMapFoundationKit/AMapFoundationKit.h>
#import <MAMapKit/MAMapKit.h>
#define VOU_HAS_AMAP 1

@interface VOUAmapPin : MAPointAnnotation
@property (nonatomic, copy) NSString *identifier;
@end
@implementation VOUAmapPin
@end

@interface VOUAmapMapView () <MAMapViewDelegate>
@property (nonatomic, strong) MAMapView *map;
@property (nonatomic, copy) NSArray<VOUAmapPin *> *currentPins;
@property (nonatomic, copy) NSArray<NSDictionary<NSString *, id> *> *pinData;
@property (nonatomic, copy) NSArray<NSArray<NSNumber *> *> *routeData;
@property (nonatomic, strong) MAPolyline *path;
@end

#else
#define VOU_HAS_AMAP 0
#endif

@implementation VOUAmapMapView

+ (BOOL)hasSDK {
#if VOU_HAS_AMAP
    return YES;
#else
    return NO;
#endif
}

- (BOOL)activateWithKey:(NSString *)key worldwide:(BOOL)worldwide {
#if VOU_HAS_AMAP
    if (self.map) { return YES; }
    [MAMapView updatePrivacyShow:AMapPrivacyShowStatusDidShow privacyInfo:AMapPrivacyInfoStatusDidContain];
    [MAMapView updatePrivacyAgree:AMapPrivacyAgreeStatusDidAgree];
    [AMapServices sharedServices].apiKey = key;
    MAMapView.loadWorldVectorMap = worldwide;
    MAMapView *map = [[MAMapView alloc] initWithFrame:self.bounds];
    if (!map) { return NO; }
    map.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    map.delegate = self;
    map.showsUserLocation = YES;
    map.showsScale = YES;
    self.map = map;
    [self addSubview:map];
    return YES;
#else
    return NO;
#endif
}

- (void)setCameraLatitude:(double)latitude longitude:(double)longitude
             latitudeSpan:(double)latitudeSpan longitudeSpan:(double)longitudeSpan {
#if VOU_HAS_AMAP
    CLLocationCoordinate2D center = CLLocationCoordinate2DMake(latitude, longitude);
    MACoordinateSpan span = MACoordinateSpanMake(latitudeSpan, longitudeSpan);
    [self.map setRegion:MACoordinateRegionMake(center, span) animated:NO];
#endif
}

- (void)updatePins:(NSArray<NSDictionary<NSString *, id> *> *)pins
             route:(NSArray<NSArray<NSNumber *> *> *)route
          selected:(NSString *)selected {
#if VOU_HAS_AMAP
    if (![self.pinData isEqualToArray:pins]) {
        if (self.currentPins.count) { [self.map removeAnnotations:self.currentPins]; }
        NSMutableArray<VOUAmapPin *> *annotations = [NSMutableArray arrayWithCapacity:pins.count];
        for (NSDictionary<NSString *, id> *item in pins) {
            VOUAmapPin *pin = [VOUAmapPin new];
            pin.identifier = item[@"id"];
            pin.title = item[@"title"];
            pin.coordinate = CLLocationCoordinate2DMake([item[@"latitude"] doubleValue],
                                                        [item[@"longitude"] doubleValue]);
            [annotations addObject:pin];
        }
        self.currentPins = annotations;
        self.pinData = pins;
        [self.map addAnnotations:annotations];
    }
    if (![self.routeData isEqualToArray:route]) {
        if (self.path) { [self.map removeOverlay:self.path]; }
        self.path = nil;
        self.routeData = route;
        if (route.count >= 2) {
            CLLocationCoordinate2D *points = calloc(route.count, sizeof(CLLocationCoordinate2D));
            if (points) {
                for (NSUInteger index = 0; index < route.count; index++) {
                    points[index] = CLLocationCoordinate2DMake(route[index][0].doubleValue,
                                                               route[index][1].doubleValue);
                }
                self.path = [MAPolyline polylineWithCoordinates:points count:route.count];
                free(points);
                if (self.path) { [self.map addOverlay:self.path]; }
            }
        }
    }
    for (VOUAmapPin *pin in self.currentPins) {
        BOOL isSelected = [self.map.selectedAnnotations containsObject:pin];
        if ([pin.identifier isEqualToString:selected] && !isSelected) {
            [self.map selectAnnotation:pin animated:NO];
        } else if (![pin.identifier isEqualToString:selected] && isSelected) {
            [self.map deselectAnnotation:pin animated:NO];
        }
    }
#endif
}

#if VOU_HAS_AMAP
- (MAAnnotationView *)mapView:(MAMapView *)mapView viewForAnnotation:(id<MAAnnotation>)annotation {
    if (![annotation isKindOfClass:VOUAmapPin.class]) { return nil; }
    static NSString *identifier = @"VouserMapPin";
    MAPinAnnotationView *view = (MAPinAnnotationView *)[mapView dequeueReusableAnnotationViewWithIdentifier:identifier];
    if (!view) { view = [[MAPinAnnotationView alloc] initWithAnnotation:annotation reuseIdentifier:identifier]; }
    view.annotation = annotation;
    view.canShowCallout = YES;
    return view;
}

- (void)mapView:(MAMapView *)mapView didSelectAnnotationView:(MAAnnotationView *)view {
    if ([view.annotation isKindOfClass:VOUAmapPin.class] && self.onSelection) {
        self.onSelection(((VOUAmapPin *)view.annotation).identifier);
    }
}

- (MAOverlayRenderer *)mapView:(MAMapView *)mapView rendererForOverlay:(id<MAOverlay>)overlay {
    if (![overlay isKindOfClass:MAPolyline.class]) { return nil; }
    MAPolylineRenderer *line = [[MAPolylineRenderer alloc] initWithPolyline:(MAPolyline *)overlay];
    line.strokeColor = UIColor.systemIndigoColor;
    line.lineWidth = 6;
    return line;
}
#endif

@end
