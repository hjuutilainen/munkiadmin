//
//  MAImageGridView.h
//  MunkiAdmin
//

#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

/*
 A grid of images with titles, replacing the deprecated IKImageBrowserView.

 It shows the arranged objects of an array controller and keeps its
 selection in step with the controller's, both ways. Each object gives
 its image and title through key paths, and an image that changes is
 updated in place. Double-clicking an item sends doubleAction to target.
 */
@interface MAImageGridView : NSCollectionView

/*
 Shows the arranged objects of arrayController. imageKeyPath must give an
 NSImage and titleKeyPath an NSString for each object.
 */
- (void)bindToArrayController:(NSArrayController *)arrayController
                 imageKeyPath:(NSString *)imageKeyPath
                 titleKeyPath:(NSString *)titleKeyPath;

// Stops observing the array controller. Also done when the view is deallocated.
- (void)unbindArrayController;

// The item size from 0.0 (smallest) to 1.0 (largest), like IKImageBrowserView's zoomValue
@property (nonatomic) double zoomValue;

@property (nullable, weak) id target;
@property (nullable) SEL doubleAction;

@end

NS_ASSUME_NONNULL_END
