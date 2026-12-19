//
//  PreferencesController.h
//  MunkiAdmin
//
//  Created by Hannes Juutilainen on 1.6.2010.
//  Copyright 2010. All rights reserved.
//

#import "MAPreferences.h"
#import "MACoreDataManager.h"
#import "MAMunkiAdmin_AppDelegate.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

static NSString * const MAExternalScriptEditorPathDefaultsKey = @"externalScriptEditorPath";

@implementation MAPreferences

- (void)installExternalScriptEditorPreferencesUI
{
    NSView *view = self.munkiView;
    if (!view || [view viewWithTag:0xE5C7]) {
        return;
    }
    
    /*
     Make room under Pkginfo for Script editor. Growing height adds space at
     the top in AppKit coords, so shift existing controls up by the same
     amount. Pin children with MaxYMargin (not the XIB's MinYMargin) so
     switchViews' setContentView: cannot drag them to the bottom — that was
     the large top gap, duplicated Version labels, and clipped footer.
     */
    const CGFloat extra = 72.0;
    const NSAutoresizingMaskOptions pinTop = NSViewMaxXMargin | NSViewMaxYMargin;
    
    NSRect viewFrame = view.frame;
    viewFrame.size.height += extra;
    view.frame = viewFrame;
    view.autoresizingMask = NSViewNotSizable;
    
    for (NSView *sub in [view.subviews copy]) {
        NSRect f = sub.frame;
        f.origin.y += extra;
        sub.frame = f;
        sub.autoresizingMask = pinTop;
    }
    
    // Match the makepkginfo / makecatalogs row: label + field + buttons on one line.
    NSTextField *label = [[NSTextField alloc] initWithFrame:NSMakeRect(55, 36, 130, 17)];
    label.editable = NO;
    label.bordered = NO;
    label.drawsBackground = NO;
    label.alignment = NSTextAlignmentRight;
    label.stringValue = NSLocalizedString(@"Script editor:", @"");
    label.font = [NSFont systemFontOfSize:[NSFont systemFontSize]];
    label.autoresizingMask = pinTop;
    [view addSubview:label];
    
    NSTextField *pathField = [[NSTextField alloc] initWithFrame:NSMakeRect(190, 34, 220, 22)];
    pathField.tag = 0xE5C7;
    pathField.autoresizingMask = pinTop;
    [pathField.cell setPlaceholderString:NSLocalizedString(@"System default", @"")];
    pathField.toolTip = NSLocalizedString(@"Application used by Edit in External Editor. Leave empty for the system default.", @"");
    [pathField bind:NSValueBinding
           toObject:[NSUserDefaultsController sharedUserDefaultsController]
        withKeyPath:[NSString stringWithFormat:@"values.%@", MAExternalScriptEditorPathDefaultsKey]
            options:@{NSNullPlaceholderBindingOption: @""}];
    [view addSubview:pathField];
    
    NSButton *choose = [[NSButton alloc] initWithFrame:NSMakeRect(418, 31, 72, 26)];
    choose.bezelStyle = NSBezelStyleRounded;
    choose.controlSize = NSControlSizeSmall;
    choose.title = NSLocalizedString(@"Choose…", @"");
    choose.target = self;
    choose.action = @selector(chooseExternalScriptEditorAction:);
    choose.autoresizingMask = pinTop;
    [view addSubview:choose];
    
    NSButton *clear = [[NSButton alloc] initWithFrame:NSMakeRect(494, 31, 54, 26)];
    clear.bezelStyle = NSBezelStyleRounded;
    clear.controlSize = NSControlSizeSmall;
    clear.title = NSLocalizedString(@"Clear", @"");
    clear.target = self;
    clear.action = @selector(clearExternalScriptEditorAction:);
    clear.autoresizingMask = pinTop;
    [view addSubview:clear];
    
    NSTextField *hint = [[NSTextField alloc] initWithFrame:NSMakeRect(190, 14, 338, 14)];
    hint.editable = NO;
    hint.bordered = NO;
    hint.drawsBackground = NO;
    hint.font = [NSFont systemFontOfSize:[NSFont smallSystemFontSize]];
    hint.textColor = [NSColor secondaryLabelColor];
    hint.stringValue = NSLocalizedString(@"Leave empty to use the system default for the script file type.", @"");
    hint.autoresizingMask = pinTop;
    [view addSubview:hint];
}

- (IBAction)chooseExternalScriptEditorAction:(id)sender
{
    NSOpenPanel *panel = [NSOpenPanel openPanel];
    panel.canChooseFiles = YES;
    panel.canChooseDirectories = NO;
    panel.allowsMultipleSelection = NO;
    panel.allowedContentTypes = @[UTTypeApplication];
    panel.directoryURL = [NSURL fileURLWithPath:@"/Applications" isDirectory:YES];
    panel.message = NSLocalizedString(@"Choose the application used to edit pkginfo scripts.", @"");
    panel.prompt = NSLocalizedString(@"Choose", @"");
    
    NSString *current = [[NSUserDefaults standardUserDefaults] stringForKey:MAExternalScriptEditorPathDefaultsKey];
    if (current.length && [[NSFileManager defaultManager] fileExistsAtPath:current]) {
        panel.directoryURL = [[NSURL fileURLWithPath:current] URLByDeletingLastPathComponent];
    }
    
    if ([panel runModal] != NSModalResponseOK) {
        return;
    }
    NSURL *url = panel.URLs.firstObject;
    if (!url) {
        return;
    }
    [[NSUserDefaults standardUserDefaults] setObject:url.path forKey:MAExternalScriptEditorPathDefaultsKey];
}

- (IBAction)clearExternalScriptEditorAction:(id)sender
{
    [[NSUserDefaults standardUserDefaults] setObject:@"" forKey:MAExternalScriptEditorPathDefaultsKey];
}

- (void)awakeFromNib
{
    self.items = [[NSMutableDictionary alloc] init];
    
	NSToolbarItem *generalItem;
    generalItem = [[NSToolbarItem alloc] initWithItemIdentifier:@"General"];
    [generalItem setPaletteLabel:NSLocalizedString(@"General", @"")];
    [generalItem setLabel:NSLocalizedString(@"General", @"")];
    [generalItem setToolTip:NSLocalizedString(@"General preference options.", @"")];
    [generalItem setImage:[NSImage imageNamed:NSImageNamePreferencesGeneral]];
    [generalItem setTarget:self];
    [generalItem setAction:@selector(switchViews:)];
    [self.items setObject:generalItem forKey:@"General"];
	
	
	NSToolbarItem *munkiItem;
	munkiItem = [[NSToolbarItem alloc] initWithItemIdentifier:@"Munki"];
    [munkiItem setPaletteLabel:NSLocalizedString(@"Munki", @"")];
    [munkiItem setLabel:NSLocalizedString(@"Munki", @"")];
    [munkiItem setToolTip:NSLocalizedString(@"Munki preference options.", @"")];
    [munkiItem setImage:[NSImage imageNamed:@"MunkiAdminIcon_32x32"]];
    [munkiItem setTarget:self];
    [munkiItem setAction:@selector(switchViews:)];
    [self.items setObject:munkiItem forKey:@"Munki"];
    
    
    NSToolbarItem *importOptionsItem;
	importOptionsItem = [[NSToolbarItem alloc] initWithItemIdentifier:@"Import Options"];
    [importOptionsItem setPaletteLabel:NSLocalizedString(@"Import Options", @"")];
    [importOptionsItem setLabel:NSLocalizedString(@"Import Options", @"")];
    [importOptionsItem setToolTip:NSLocalizedString(@"Import Options", @"")];
    [importOptionsItem setImage:[NSImage imageNamed:@"packageGroupIcon_32x32"]];
    [importOptionsItem setTarget:self];
    [importOptionsItem setAction:@selector(switchViews:)];
    [self.items setObject:importOptionsItem forKey:@"Import Options"];
    
    
    NSToolbarItem *advancedItem;
	advancedItem = [[NSToolbarItem alloc] initWithItemIdentifier:@"Advanced"];
    [advancedItem setPaletteLabel:NSLocalizedString(@"Advanced", @"")];
    [advancedItem setLabel:NSLocalizedString(@"Advanced", @"")];
    [advancedItem setToolTip:NSLocalizedString(@"Advanced options.", @"")];
    [advancedItem setImage:[NSImage imageNamed:NSImageNameAdvanced]];
    [advancedItem setTarget:self];
    [advancedItem setAction:@selector(switchViews:)];
    [self.items setObject:advancedItem forKey:@"Advanced"];
    
    NSToolbarItem *appearanceItem;
	appearanceItem = [[NSToolbarItem alloc] initWithItemIdentifier:@"Appearance"];
    [appearanceItem setPaletteLabel:NSLocalizedString(@"Appearance", @"")];
    [appearanceItem setLabel:NSLocalizedString(@"Appearance", @"")];
    [appearanceItem setToolTip:NSLocalizedString(@"Appearance options.", @"")];
    [appearanceItem setImage:[NSImage imageNamed:NSImageNameColorPanel]];
    [appearanceItem setTarget:self];
    [appearanceItem setAction:@selector(switchViews:)];
    [self.items setObject:appearanceItem forKey:@"Appearance"];
	
    //any other items you want to add, do so here.
    //after you are done, just do all the toolbar stuff.
    //myWindow is an outlet pointing to the Preferences Window you made to hold all these custom views.
	
    self.toolbar = [[NSToolbar alloc] initWithIdentifier:@"preferencePanes"];
    [self.toolbar setDelegate:self];
    [self.toolbar setAllowsUserCustomization:NO];
    [self.toolbar setAutosavesConfiguration:NO];
    [self.preferencesWindow setToolbar:self.toolbar];
	[self.preferencesWindow setShowsResizeIndicator:NO];
	[self.preferencesWindow setShowsToolbarButton:NO];
    [self.preferencesWindow center];
	[self.preferencesWindow makeKeyAndOrderFront:self];
    [self installExternalScriptEditorPreferencesUI];
    [self switchViews:nil];
    
    /*
     Add observers for the sidebar related defaults keys.
     We need to update the sidebar when these change.
     */
    [[NSUserDefaultsController sharedUserDefaultsController] addObserver:self
                                                              forKeyPath:@"values.sidebarInstallerTypesVisible"
                                                                 options:NSKeyValueObservingOptionNew
                                                                 context:NULL];
    [[NSUserDefaultsController sharedUserDefaultsController] addObserver:self
                                                              forKeyPath:@"values.sidebarCategoriesVisible"
                                                                 options:NSKeyValueObservingOptionNew
                                                                 context:NULL];
    [[NSUserDefaultsController sharedUserDefaultsController] addObserver:self
                                                              forKeyPath:@"values.sidebarDevelopersVisible"
                                                                 options:NSKeyValueObservingOptionNew
                                                                 context:NULL];
    [[NSUserDefaultsController sharedUserDefaultsController] addObserver:self
                                                              forKeyPath:@"values.sidebarDirectoriesVisible"
                                                                 options:NSKeyValueObservingOptionNew
                                                                 context:NULL];
    [[NSUserDefaultsController sharedUserDefaultsController] addObserver:self
                                                              forKeyPath:@"values.sidebarDeveloperMinimumNumberOfPackageNames"
                                                                 options:NSKeyValueObservingOptionNew
                                                                 context:NULL];
}

- (void)switchViews:(NSToolbarItem *)item
{
    NSString *sender;
    if (item == nil) {
        sender = NSLocalizedString(@"General", @"");
        [self.toolbar setSelectedItemIdentifier:sender];
    } else {
        sender = [item label];
    }
	
    NSView *preferencesView;
    [self.preferencesWindow setTitle:sender];
	
    if ([sender isEqualToString:@"General"]) {
        preferencesView = self.generalView;
    } else if ([sender isEqualToString:@"Munki"]) {
        preferencesView = self.munkiView;
    } else if ([sender isEqualToString:@"Import Options"]) {
        preferencesView = self.importOptionsView;
    } else if ([sender isEqualToString:@"Advanced"]) {
        preferencesView = self.advancedView;
    } else if ([sender isEqualToString:@"Appearance"]) {
        preferencesView = self.appearanceView;
    } else {
        preferencesView = self.munkiView;
    }
	
    NSView *tempView = [[NSView alloc] initWithFrame:[[self.preferencesWindow contentView] frame]];
    [self.preferencesWindow setContentView:tempView];
    
    NSRect newFrame = [self.preferencesWindow frame];
    newFrame.size.height = [preferencesView frame].size.height + ([self.preferencesWindow frame].size.height - [[self.preferencesWindow contentView] frame].size.height);
    newFrame.size.width = [preferencesView frame].size.width;
    newFrame.origin.y += ([[self.preferencesWindow contentView] frame].size.height - [preferencesView frame].size.height);
    
    [self.preferencesWindow setShowsResizeIndicator:YES];
    [self.preferencesWindow setFrame:newFrame display:YES animate:YES];
    [self.preferencesWindow setContentView:preferencesView];
}


- (void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object change:(NSDictionary *)change context:(void *)context
{
    /*
     Reconfigure the package view sidebar if related defaults change
     */
    MACoreDataManager *cdManager = [MACoreDataManager sharedManager];
    NSManagedObjectContext *mainContext = [(MAMunkiAdmin_AppDelegate *)[NSApp delegate] managedObjectContext];
    if ([keyPath isEqualToString:@"values.sidebarInstallerTypesVisible"]) {
        [cdManager configureSourceListInstallerTypesSection:mainContext];
    } else if ([keyPath isEqualToString:@"values.sidebarCategoriesVisible"]) {
        [cdManager configureSourceListCategoriesSection:mainContext];
    } else if ([keyPath isEqualToString:@"values.sidebarDevelopersVisible"]) {
        [cdManager configureSourceListDevelopersSection:mainContext];
    } else if ([keyPath isEqualToString:@"values.sidebarDeveloperMinimumNumberOfPackageNames"]) {
        [cdManager configureSourceListDevelopersSection:mainContext];
    } else if ([keyPath isEqualToString:@"values.sidebarDirectoriesVisible"]) {
        [cdManager configureSourceListDirectoriesSection:mainContext];
    }
    [(MAMunkiAdmin_AppDelegate *)[NSApp delegate] updateSourceList];
}

# pragma mark -
# pragma mark NSToolbar delegate methods

- (NSToolbarItem *)toolbar:(NSToolbar *)toolbar itemForItemIdentifier:(NSString *)itemIdentifier willBeInsertedIntoToolbar:(BOOL)flag
{
    return [self.items objectForKey:itemIdentifier];
}

- (NSArray *)toolbarAllowedItemIdentifiers:(NSToolbar*)theToolbar
{
    return [self toolbarDefaultItemIdentifiers:theToolbar];
}

- (NSArray *)toolbarDefaultItemIdentifiers:(NSToolbar*)theToolbar
{
    return [NSArray arrayWithObjects:@"General", @"Appearance", @"Munki", @"Import Options", @"Advanced", nil];
}

- (NSArray *)toolbarSelectableItemIdentifiers: (NSToolbar *)toolbar
{
    return [self.items allKeys];
}

@end
