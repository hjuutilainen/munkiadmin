//
//  MAImageBrowserItem.h
//  MunkiAdmin
//
//  Created by Hannes Juutilainen on 3.6.2014.
//
//

#import <Cocoa/Cocoa.h>

// An image extracted from an installer item, shown in the icon editor's grid
@interface MAImageBrowserItem : NSObject

@property (strong) NSImage *image;
@property (strong) NSString *imageTitle;

@end
