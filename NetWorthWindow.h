//
//  NetWorthWindow.h
//  Money
//
//  Displays a graph of net worth (sum of all "included" accounts) over time.
//

#import <Cocoa/Cocoa.h>

@class NetWorthGraphView;

@protocol NetWorthGraphViewDelegate <NSObject>
// Called when the user clicks a day on the graph.
- (void) graphView:(NetWorthGraphView *)view didSelectDate:(NSDate *)date;
// Called whenever the visible date range changes.
- (void) graphViewDidChangeZoom:(NetWorthGraphView *)view;
@end

// Custom view that draws a step-line graph of net worth vs. time.
// Drag to zoom into a date range, scroll/pinch to zoom, swipe sideways to pan,
// double-click or Esc to zoom out, click to select a day.
@interface NetWorthGraphView : NSView {
	NSArray *points;		// NSArray<NSDictionary> with keys @"date" (NSDate), @"cents" and @"count" (NSNumber)
	NSPoint mouseLocation;
	BOOL hovering;
	
	// zoom state (only meaningful when zoomed == YES)
	BOOL zoomed;
	NSTimeInterval zoomStart;
	NSTimeInterval zoomEnd;
	
	// drag-to-zoom state
	BOOL dragging;
	CGFloat dragStartX;
	CGFloat dragCurrentX;
	
	NSDate *selectedDate;
	id<NetWorthGraphViewDelegate> delegate;	// not retained
}

- (void) setPoints:(NSArray *)points;

- (void) setDelegate:(id<NetWorthGraphViewDelegate>)delegate;

- (NSDate *) selectedDate;

- (BOOL) isZoomed;
- (IBAction) resetZoom:(id)sender;

@end


@interface NetWorthWindow : NSWindowController <NetWorthGraphViewDelegate, NSTableViewDataSource, NSTableViewDelegate> {
	NetWorthGraphView *graphView;
	NSButton *showAllButton;
	NSTextField *dayLabel;
	NSTableView *tableView;
	NSArray *dayTransactions;	// transactions on the selected day
}

- (void) refresh;

- (NSView *) printView;

// item validation protocols
- (BOOL)validateMenuItem:(NSMenuItem *)menuItem;

@end
