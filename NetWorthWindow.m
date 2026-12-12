//
//  NetWorthWindow.m
//  Money
//
//  Displays a graph of net worth (sum of all "included" accounts) over time.
//

#import "NetWorthWindow.h"

#import "AccountDocument.h"

// Margins around the plot area (room for axis labels).
static const CGFloat kLeftMargin = 90.0;
static const CGFloat kRightMargin = 24.0;
static const CGFloat kTopMargin = 24.0;
static const CGFloat kBottomMargin = 40.0;

static const NSTimeInterval kDay = 86400;
// smallest date range the graph can be zoomed into
static const NSTimeInterval kMinimumSpan = 3 * kDay;
// a drag shorter than this (in points) is treated as a click
static const CGFloat kDragThreshold = 4.0;

// Rounds a raw tick spacing up to a "nice" value: 1, 2 or 5 times a power of ten.
static double niceStep(double raw){
	if( raw <= 0 )
		return 1;
	double magnitude = pow(10, floor(log10(raw)));
	double fraction = raw / magnitude;
	double nice;
	if( fraction <= 1 )
		nice = 1;
	else if( fraction <= 2 )
		nice = 2;
	else if( fraction <= 5 )
		nice = 5;
	else
		nice = 10;
	return nice * magnitude;
}

static NSTimeInterval timeOf(NSDictionary *point){
	return [[point objectForKey:@"date"] timeIntervalSinceReferenceDate];
}

static double dollarsOf(NSDictionary *point){
	return [[point objectForKey:@"cents"] doubleValue] / 100.0;
}

@implementation NetWorthGraphView

- (id) initWithFrame:(NSRect)frameRect{
	self = [super initWithFrame:frameRect];
	if( self ){
		points = [[NSArray alloc] init];
		NSTrackingArea *area = [[[NSTrackingArea alloc] initWithRect:NSZeroRect
															options:NSTrackingMouseMoved | NSTrackingMouseEnteredAndExited | NSTrackingActiveInKeyWindow | NSTrackingInVisibleRect
															  owner:self
														   userInfo:nil] autorelease];
		[self addTrackingArea:area];
	}
	return self;
}

- (void) dealloc{
	[points release];
	[selectedDate release];
	[super dealloc];
}

- (void) setPoints:(NSArray *)newPoints{
	[points autorelease];
	points = [newPoints copy];
	// keep the current zoom, but make sure it still fits the (possibly changed) data
	if( zoomed )
		[self setVisibleStart:zoomStart end:zoomEnd];
	[self setNeedsDisplay:YES];
}

- (void) setDelegate:(id<NetWorthGraphViewDelegate>)aDelegate{
	delegate = aDelegate;
}

- (NSDate *) selectedDate{
	return selectedDate;
}

- (BOOL) acceptsFirstResponder{
	return YES;
}

#pragma mark Geometry

- (NSRect) plotRect{
	NSRect bounds = [self bounds];
	return NSMakeRect(kLeftMargin, kBottomMargin,
					  NSWidth(bounds) - kLeftMargin - kRightMargin,
					  NSHeight(bounds) - kTopMargin - kBottomMargin);
}

// Full extent of the data: first transaction through today.
- (NSTimeInterval) fullStart{
	return timeOf([points firstObject]);
}

- (NSTimeInterval) fullEnd{
	NSTimeInterval end = MAX(timeOf([points lastObject]), [NSDate timeIntervalSinceReferenceDate]);
	return MAX(end, [self fullStart] + kDay);
}

// Currently displayed extent.
- (NSTimeInterval) visibleStart{
	return zoomed ? zoomStart : [self fullStart];
}

- (NSTimeInterval) visibleEnd{
	return zoomed ? zoomEnd : [self fullEnd];
}

- (CGFloat) xForTime:(NSTimeInterval)t{
	NSRect plot = [self plotRect];
	return NSMinX(plot) + (t - [self visibleStart]) / ([self visibleEnd] - [self visibleStart]) * NSWidth(plot);
}

- (NSTimeInterval) timeForX:(CGFloat)x{
	NSRect plot = [self plotRect];
	return [self visibleStart] + (x - NSMinX(plot)) / NSWidth(plot) * ([self visibleEnd] - [self visibleStart]);
}

// Index of the visible point closest horizontally to x, or NSNotFound if none are visible.
- (NSUInteger) nearestPointIndexToX:(CGFloat)x{
	NSTimeInterval start = [self visibleStart], end = [self visibleEnd];
	NSUInteger best = NSNotFound;
	CGFloat bestDistance = CGFLOAT_MAX;
	for( NSUInteger i = 0; i < [points count]; i++ ){
		NSTimeInterval t = timeOf([points objectAtIndex:i]);
		if( t < start )
			continue;
		if( t > end )
			break;
		CGFloat distance = fabs([self xForTime:t] - x);
		if( distance < bestDistance ){
			bestDistance = distance;
			best = i;
		}
	}
	return best;
}

#pragma mark Zooming

- (BOOL) isZoomed{
	return zoomed;
}

// Sets the visible range, clamped to the data's extent and the minimum span.
- (void) setVisibleStart:(NSTimeInterval)start end:(NSTimeInterval)end{
	if( [points count] == 0 ){
		zoomed = NO;
	} else {
		NSTimeInterval fullStart = [self fullStart], fullEnd = [self fullEnd];
		if( end - start < kMinimumSpan ){
			NSTimeInterval center = (start + end) / 2;
			start = center - kMinimumSpan / 2;
			end = center + kMinimumSpan / 2;
		}
		if( end - start >= fullEnd - fullStart ){
			zoomed = NO;
		} else {
			// slide the window back inside the data range
			if( start < fullStart ){
				end += fullStart - start;
				start = fullStart;
			}
			if( end > fullEnd ){
				start -= end - fullEnd;
				end = fullEnd;
			}
			zoomed = YES;
			zoomStart = start;
			zoomEnd = end;
		}
	}
	[self setNeedsDisplay:YES];
	[delegate graphViewDidChangeZoom:self];
}

- (void) zoomByFactor:(double)factor aroundX:(CGFloat)x{
	if( [points count] == 0 || factor <= 0 )
		return;
	NSTimeInterval anchor = [self timeForX:x];
	NSTimeInterval start = [self visibleStart], end = [self visibleEnd];
	[self setVisibleStart:anchor - (anchor - start) * factor end:anchor + (end - anchor) * factor];
}

- (IBAction) resetZoom:(id)sender{
	[self setVisibleStart:0 end:DBL_MAX];
}

#pragma mark Mouse & keyboard

- (void) mouseMoved:(NSEvent *)event{
	mouseLocation = [self convertPoint:[event locationInWindow] fromView:nil];
	hovering = YES;
	[self setNeedsDisplay:YES];
}

- (void) mouseExited:(NSEvent *)event{
	hovering = NO;
	[self setNeedsDisplay:YES];
}

- (void) mouseDown:(NSEvent *)event{
	[[self window] makeFirstResponder:self];
	if( [event clickCount] == 2 ){
		[self resetZoom:self];
		return;
	}
	NSPoint p = [self convertPoint:[event locationInWindow] fromView:nil];
	dragStartX = dragCurrentX = p.x;
	dragging = NO;
}

- (void) mouseDragged:(NSEvent *)event{
	NSPoint p = [self convertPoint:[event locationInWindow] fromView:nil];
	NSRect plot = [self plotRect];
	dragCurrentX = MAX(NSMinX(plot), MIN(NSMaxX(plot), p.x));
	if( fabs(dragCurrentX - dragStartX) > kDragThreshold )
		dragging = YES;
	[self setNeedsDisplay:YES];
}

- (void) mouseUp:(NSEvent *)event{
	NSPoint p = [self convertPoint:[event locationInWindow] fromView:nil];
	if( dragging ){
		// zoom into the dragged range
		dragging = NO;
		NSTimeInterval a = [self timeForX:MIN(dragStartX, dragCurrentX)];
		NSTimeInterval b = [self timeForX:MAX(dragStartX, dragCurrentX)];
		[self setVisibleStart:a end:b];
	} else if( [event clickCount] == 1 && NSPointInRect(p, [self plotRect]) ){
		// select the nearest day that has transactions
		NSUInteger index = [self nearestPointIndexToX:p.x];
		if( index != NSNotFound ){
			[selectedDate autorelease];
			selectedDate = [[[points objectAtIndex:index] objectForKey:@"date"] retain];
			[self setNeedsDisplay:YES];
			[delegate graphView:self didSelectDate:selectedDate];
		}
	}
}

- (void) scrollWheel:(NSEvent *)event{
	if( [points count] == 0 )
		return;
	NSPoint p = [self convertPoint:[event locationInWindow] fromView:nil];
	CGFloat dx = [event scrollingDeltaX], dy = [event scrollingDeltaY];
	BOOL precise = [event hasPreciseScrollingDeltas];
	if( fabs(dx) > fabs(dy) ){
		// horizontal swipe pans through time
		if( !zoomed )
			return;
		NSTimeInterval span = zoomEnd - zoomStart;
		NSTimeInterval shift = -dx * (precise ? 1 : 10) * span / NSWidth([self plotRect]);
		[self setVisibleStart:zoomStart + shift end:zoomEnd + shift];
	} else if( dy != 0 ){
		// vertical scroll zooms around the pointer (scroll up = zoom in)
		double factor = exp(-dy * (precise ? 0.01 : 0.1));
		[self zoomByFactor:factor aroundX:p.x];
	}
}

- (void) magnifyWithEvent:(NSEvent *)event{
	NSPoint p = [self convertPoint:[event locationInWindow] fromView:nil];
	[self zoomByFactor:1.0 / (1.0 + [event magnification]) aroundX:p.x];
}

- (void) keyDown:(NSEvent *)event{
	if( [event keyCode] == 53 )	// Esc
		[self resetZoom:self];
	else
		[super keyDown:event];
}

#pragma mark Drawing

- (void) drawString:(NSString *)string at:(NSPoint)point alignment:(NSTextAlignment)alignment attributes:(NSDictionary *)attributes{
	NSSize size = [string sizeWithAttributes:attributes];
	if( alignment == NSTextAlignmentRight )
		point.x -= size.width;
	else if( alignment == NSTextAlignmentCenter )
		point.x -= size.width / 2;
	point.y -= size.height / 2;
	[string drawAtPoint:point withAttributes:attributes];
}

- (void) drawRect:(NSRect)dirtyRect{
	NSRect bounds = [self bounds];
	[[NSColor textBackgroundColor] set];
	NSRectFill(bounds);

	NSDictionary *labelAttributes = @{ NSFontAttributeName: [NSFont systemFontOfSize:[NSFont smallSystemFontSize]],
									   NSForegroundColorAttributeName: [NSColor secondaryLabelColor] };
	NSDictionary *messageAttributes = @{ NSFontAttributeName: [NSFont systemFontOfSize:[NSFont systemFontSize]],
										 NSForegroundColorAttributeName: [NSColor secondaryLabelColor] };

	if( [points count] == 0 ){
		[self drawString:@"No transactions" at:NSMakePoint(NSMidX(bounds), NSMidY(bounds)) alignment:NSTextAlignmentCenter attributes:messageAttributes];
		return;
	}

	NSRect plot = [self plotRect];
	if( NSWidth(plot) < 10 || NSHeight(plot) < 10 )
		return;

	NSTimeInterval startTime = [self visibleStart];
	NSTimeInterval endTime = [self visibleEnd];
	NSTimeInterval span = endTime - startTime;

	// --- Visible data: the value carried in from before the range, plus points inside it ---
	NSDictionary *carry = nil;
	NSUInteger firstVisible = NSNotFound, lastVisible = NSNotFound;
	for( NSUInteger i = 0; i < [points count]; i++ ){
		NSTimeInterval t = timeOf([points objectAtIndex:i]);
		if( t <= startTime )
			carry = [points objectAtIndex:i];
		else if( t <= endTime ){
			if( firstVisible == NSNotFound )
				firstVisible = i;
			lastVisible = i;
		} else
			break;
	}

	double minValue = DBL_MAX, maxValue = -DBL_MAX;
	if( carry ){
		minValue = maxValue = dollarsOf(carry);
	}
	if( firstVisible != NSNotFound ){
		for( NSUInteger i = firstVisible; i <= lastVisible; i++ ){
			double value = dollarsOf([points objectAtIndex:i]);
			minValue = MIN(minValue, value);
			maxValue = MAX(maxValue, value);
		}
	}
	if( !carry && firstVisible == NSNotFound ){
		[self drawString:@"No transactions in this range" at:NSMakePoint(NSMidX(bounds), NSMidY(bounds)) alignment:NSTextAlignmentCenter attributes:messageAttributes];
		return;
	}
	if( maxValue - minValue < 1 ){
		// flat line; give it some vertical room
		double pad = MAX(fabs(maxValue) * 0.1, 100);
		minValue -= pad;
		maxValue += pad;
	}
	double step = niceStep((maxValue - minValue) / 5);
	double lowValue = floor(minValue / step) * step;
	double highValue = ceil(maxValue / step) * step;

	CGFloat (^yForValue)(double) = ^CGFloat(double v){
		return NSMinY(plot) + (v - lowValue) / (highValue - lowValue) * NSHeight(plot);
	};

	// --- Y axis grid & labels ---
	NSNumberFormatter *axisFormatter = [[[NSNumberFormatter alloc] init] autorelease];
	[axisFormatter setNumberStyle:NSNumberFormatterCurrencyStyle];
	[axisFormatter setMaximumFractionDigits:0];

	NSBezierPath *grid = [NSBezierPath bezierPath];
	[grid setLineWidth:1];
	for( double v = lowValue; v <= highValue + step / 2; v += step ){
		CGFloat y = round(yForValue(v)) + 0.5;
		[grid moveToPoint:NSMakePoint(NSMinX(plot), y)];
		[grid lineToPoint:NSMakePoint(NSMaxX(plot), y)];
		[self drawString:[axisFormatter stringFromNumber:@(v)] at:NSMakePoint(NSMinX(plot) - 8, y) alignment:NSTextAlignmentRight attributes:labelAttributes];
	}

	// --- X axis grid & labels ---
	NSDateFormatter *dateFormatter = [[[NSDateFormatter alloc] init] autorelease];
	if( span > 2 * 365 * kDay )
		[dateFormatter setLocalizedDateFormatFromTemplate:@"yyyy"];
	else if( span > 60 * kDay )
		[dateFormatter setLocalizedDateFormatFromTemplate:@"MMMyyyy"];
	else
		[dateFormatter setLocalizedDateFormatFromTemplate:@"MMMd"];

	int xTicks = MAX(2, (int)(NSWidth(plot) / 110));
	for( int i = 0; i <= xTicks; i++ ){
		NSTimeInterval t = startTime + span * i / xTicks;
		CGFloat x = round([self xForTime:t]) + 0.5;
		[grid moveToPoint:NSMakePoint(x, NSMinY(plot))];
		[grid lineToPoint:NSMakePoint(x, NSMaxY(plot))];
		NSString *label = [dateFormatter stringFromDate:[NSDate dateWithTimeIntervalSinceReferenceDate:t]];
		[self drawString:label at:NSMakePoint(x, NSMinY(plot) - 14) alignment:NSTextAlignmentCenter attributes:labelAttributes];
	}
	[[NSColor gridColor] set];
	[grid stroke];

	// emphasize the zero line when net worth crosses zero
	if( lowValue < 0 && highValue > 0 ){
		NSBezierPath *zero = [NSBezierPath bezierPath];
		CGFloat y = round(yForValue(0)) + 0.5;
		[zero moveToPoint:NSMakePoint(NSMinX(plot), y)];
		[zero lineToPoint:NSMakePoint(NSMaxX(plot), y)];
		[zero setLineWidth:1];
		[[NSColor tertiaryLabelColor] set];
		[zero stroke];
	}

	// --- Net worth line (step function: value holds until the next transaction date) ---
	NSBezierPath *line = [NSBezierPath bezierPath];
	CGFloat lineStartX;
	CGFloat previousY;
	if( carry ){
		lineStartX = NSMinX(plot);
		previousY = yForValue(dollarsOf(carry));
		[line moveToPoint:NSMakePoint(lineStartX, previousY)];
	} else {
		NSDictionary *first = [points objectAtIndex:firstVisible];
		lineStartX = [self xForTime:timeOf(first)];
		previousY = yForValue(dollarsOf(first));
		[line moveToPoint:NSMakePoint(lineStartX, previousY)];
	}
	if( firstVisible != NSNotFound ){
		for( NSUInteger i = firstVisible; i <= lastVisible; i++ ){
			NSDictionary *p = [points objectAtIndex:i];
			CGFloat x = [self xForTime:timeOf(p)];
			CGFloat y = yForValue(dollarsOf(p));
			[line lineToPoint:NSMakePoint(x, previousY)];
			[line lineToPoint:NSMakePoint(x, y)];
			previousY = y;
		}
	}
	[line lineToPoint:NSMakePoint(NSMaxX(plot), previousY)];

	// translucent fill beneath the line, down to zero (or the bottom of the plot)
	CGFloat baseline = yForValue(MAX(lowValue, MIN(0, highValue)));
	NSBezierPath *fill = [[line copy] autorelease];
	[fill lineToPoint:NSMakePoint(NSMaxX(plot), baseline)];
	[fill lineToPoint:NSMakePoint(lineStartX, baseline)];
	[fill closePath];

	NSColor *accent = [NSColor controlAccentColor];
	[NSGraphicsContext saveGraphicsState];
	NSRectClip(plot);
	[[accent colorWithAlphaComponent:0.15] set];
	[fill fill];
	[accent set];
	[line setLineWidth:2];
	[line setLineJoinStyle:NSLineJoinStyleRound];
	[line stroke];
	[NSGraphicsContext restoreGraphicsState];

	// --- Selected day marker ---
	if( selectedDate && firstVisible != NSNotFound ){
		for( NSUInteger i = firstVisible; i <= lastVisible; i++ ){
			NSDictionary *p = [points objectAtIndex:i];
			if( [[p objectForKey:@"date"] isEqualToDate:selectedDate] ){
				CGFloat x = round([self xForTime:timeOf(p)]) + 0.5;
				CGFloat y = yForValue(dollarsOf(p));
				NSBezierPath *marker = [NSBezierPath bezierPath];
				[marker moveToPoint:NSMakePoint(x, NSMinY(plot))];
				[marker lineToPoint:NSMakePoint(x, NSMaxY(plot))];
				[marker setLineWidth:2];
				[[accent colorWithAlphaComponent:0.5] set];
				[marker stroke];
				NSBezierPath *ring = [NSBezierPath bezierPathWithOvalInRect:NSMakeRect(x - 5, y - 5, 10, 10)];
				[[NSColor textBackgroundColor] set];
				[ring fill];
				[ring setLineWidth:2];
				[accent set];
				[ring stroke];
				break;
			}
		}
	}

	// --- Drag-to-zoom selection ---
	if( dragging ){
		NSRect selection = NSMakeRect(MIN(dragStartX, dragCurrentX), NSMinY(plot),
									  fabs(dragCurrentX - dragStartX), NSHeight(plot));
		[[accent colorWithAlphaComponent:0.2] set];
		NSRectFillUsingOperation(selection, NSCompositingOperationSourceOver);
		[[accent colorWithAlphaComponent:0.6] set];
		NSFrameRect(selection);
	}

	// --- Hover readout (snaps to the nearest day with transactions) ---
	if( hovering && !dragging && NSPointInRect(mouseLocation, plot) ){
		NSUInteger index = [self nearestPointIndexToX:mouseLocation.x];
		if( index != NSNotFound ){
			NSDictionary *current = [points objectAtIndex:index];
			double value = dollarsOf(current);
			CGFloat x = [self xForTime:timeOf(current)];
			CGFloat y = yForValue(value);

			NSBezierPath *cursor = [NSBezierPath bezierPath];
			[cursor moveToPoint:NSMakePoint(round(x) + 0.5, NSMinY(plot))];
			[cursor lineToPoint:NSMakePoint(round(x) + 0.5, NSMaxY(plot))];
			[[NSColor secondaryLabelColor] set];
			[cursor stroke];

			[accent set];
			[[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(x - 4, y - 4, 8, 8)] fill];

			NSNumberFormatter *valueFormatter = [[[NSNumberFormatter alloc] init] autorelease];
			[valueFormatter setNumberStyle:NSNumberFormatterCurrencyStyle];
			NSDateFormatter *hoverDateFormatter = [[[NSDateFormatter alloc] init] autorelease];
			[hoverDateFormatter setDateStyle:NSDateFormatterMediumStyle];
			[hoverDateFormatter setTimeStyle:NSDateFormatterNoStyle];

			NSInteger count = [[current objectForKey:@"count"] integerValue];
			NSString *text = [NSString stringWithFormat:@"%@\n%@\n%ld transaction%@ – click to view",
							  [hoverDateFormatter stringFromDate:[current objectForKey:@"date"]],
							  [valueFormatter stringFromNumber:@(value)],
							  (long)count, count == 1 ? @"" : @"s"];
			NSDictionary *attributes = @{ NSFontAttributeName: [NSFont systemFontOfSize:[NSFont smallSystemFontSize]],
										  NSForegroundColorAttributeName: [NSColor labelColor] };
			NSSize size = [text sizeWithAttributes:attributes];
			NSRect box = NSMakeRect(x + 10, y + 10, size.width + 12, size.height + 8);
			// keep the readout inside the plot
			if( NSMaxX(box) > NSMaxX(plot) )
				box.origin.x = x - 10 - NSWidth(box);
			if( NSMaxY(box) > NSMaxY(plot) )
				box.origin.y = y - 10 - NSHeight(box);
			if( NSMinY(box) < NSMinY(plot) )
				box.origin.y = NSMinY(plot);

			NSBezierPath *boxPath = [NSBezierPath bezierPathWithRoundedRect:box xRadius:5 yRadius:5];
			[[NSColor windowBackgroundColor] set];
			[boxPath fill];
			[[NSColor separatorColor] set];
			[boxPath stroke];
			[text drawAtPoint:NSMakePoint(NSMinX(box) + 6, NSMinY(box) + 4) withAttributes:attributes];
		}
	}
}

@end


@implementation NetWorthWindow

- (id) init{
	const CGFloat width = 760, height = 620, headerHeight = 32, labelHeight = 26;

	NSWindow *window = [[[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, width, height)
													styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable
													  backing:NSBackingStoreBuffered
														defer:YES] autorelease];
	[window setReleasedWhenClosed:NO];
	[window setMinSize:NSMakeSize(480, 400)];
	[window center];

	self = [super initWithWindow:window];
	if( !self )
		return nil;

	NSView *content = [window contentView];

	// --- Header: usage hint + "Show All" button ---
	NSTextField *hint = [NSTextField labelWithString:@"Drag or scroll to zoom · Swipe sideways to pan · Click a day to see its transactions"];
	[hint setFont:[NSFont systemFontOfSize:[NSFont smallSystemFontSize]]];
	[hint setTextColor:[NSColor secondaryLabelColor]];
	[hint setLineBreakMode:NSLineBreakByTruncatingTail];
	[hint setFrame:NSMakeRect(12, height - headerHeight + 8, width - 130, 16)];
	[hint setAutoresizingMask:NSViewWidthSizable | NSViewMinYMargin];
	[content addSubview:hint];

	showAllButton = [[NSButton buttonWithTitle:@"Show All" target:nil action:@selector(resetZoom:)] retain];
	[showAllButton setControlSize:NSControlSizeSmall];
	[showAllButton setFont:[NSFont systemFontOfSize:[NSFont smallSystemFontSize]]];
	[showAllButton sizeToFit];
	[showAllButton setFrameOrigin:NSMakePoint(width - NSWidth([showAllButton frame]) - 12,
											  height - headerHeight + (headerHeight - NSHeight([showAllButton frame])) / 2)];
	[showAllButton setAutoresizingMask:NSViewMinXMargin | NSViewMinYMargin];
	[showAllButton setEnabled:NO];
	[content addSubview:showAllButton];

	// --- Split view: graph on top, transactions for the selected day below ---
	NSSplitView *split = [[[NSSplitView alloc] initWithFrame:NSMakeRect(0, 0, width, height - headerHeight)] autorelease];
	[split setVertical:NO];
	[split setDividerStyle:NSSplitViewDividerStyleThin];
	[split setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
	[content addSubview:split];

	CGFloat graphHeight = round((height - headerHeight) * 0.62);
	CGFloat bottomHeight = height - headerHeight - graphHeight;

	graphView = [[NetWorthGraphView alloc] initWithFrame:NSMakeRect(0, 0, width, graphHeight)];
	[graphView setDelegate:self];
	[showAllButton setTarget:graphView];
	[split addSubview:graphView];

	NSView *bottom = [[[NSView alloc] initWithFrame:NSMakeRect(0, 0, width, bottomHeight)] autorelease];
	[split addSubview:bottom];

	dayLabel = [[NSTextField labelWithString:@""] retain];
	[dayLabel setFont:[NSFont boldSystemFontOfSize:[NSFont systemFontSize]]];
	[dayLabel setLineBreakMode:NSLineBreakByTruncatingTail];
	[dayLabel setFrame:NSMakeRect(12, bottomHeight - labelHeight + 4, width - 24, 18)];
	[dayLabel setAutoresizingMask:NSViewWidthSizable | NSViewMinYMargin];
	[bottom addSubview:dayLabel];

	NSScrollView *scroll = [[[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, width, bottomHeight - labelHeight)] autorelease];
	[scroll setHasVerticalScroller:YES];
	[scroll setAutohidesScrollers:YES];
	[scroll setBorderType:NSNoBorder];
	[scroll setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
	[bottom addSubview:scroll];

	tableView = [[NSTableView alloc] initWithFrame:[[scroll contentView] bounds]];
	[tableView setUsesAlternatingRowBackgroundColors:YES];
	[tableView setColumnAutoresizingStyle:NSTableViewUniformColumnAutoresizingStyle];
	[tableView setAllowsMultipleSelection:YES];
	NSArray *columns = @[ @[@"account", @"Account", @110],
						  @[@"ref", @"Ref", @50],
						  @[@"payee", @"Payee", @160],
						  @[@"category", @"Category", @120],
						  @[@"memo", @"Memo", @150],
						  @[@"amount", @"Amount", @90] ];
	for( NSArray *spec in columns ){
		NSTableColumn *column = [[[NSTableColumn alloc] initWithIdentifier:[spec objectAtIndex:0]] autorelease];
		[column setTitle:[spec objectAtIndex:1]];
		[column setWidth:[[spec objectAtIndex:2] doubleValue]];
		if( [[spec objectAtIndex:0] isEqualToString:@"amount"] )
			[[column headerCell] setAlignment:NSTextAlignmentRight];
		[tableView addTableColumn:column];
	}
	[tableView setDataSource:self];
	[tableView setDelegate:self];
	[scroll setDocumentView:tableView];

	// let the graph absorb most of any window resizing
	[split setHoldingPriority:NSLayoutPriorityDefaultLow - 1 forSubviewAtIndex:0];
	[split adjustSubviews];

	dayTransactions = [[NSArray alloc] init];
	[self setWindowFrameAutosaveName:@"NetWorthGraph"];
	[self updateDayLabel];

	return self;
}

- (void) dealloc{
	[graphView setDelegate:nil];
	[tableView setDataSource:nil];
	[tableView setDelegate:nil];
	[graphView release];
	[showAllButton release];
	[dayLabel release];
	[tableView release];
	[dayTransactions release];
	[super dealloc];
}

- (NSString *) windowTitleForDocumentDisplayName:(NSString *)displayName{
	return @"Net Worth";
}

- (void) refresh{
	AccountDocument *document = (AccountDocument *)[self document];
	[graphView setPoints:document ? [document netWorthHistory] : @[]];
	[self reloadDayTransactions];
}

// Reloads the transaction list for the day currently selected on the graph.
- (void) reloadDayTransactions{
	AccountDocument *document = (AccountDocument *)[self document];
	NSDate *date = [graphView selectedDate];
	[dayTransactions autorelease];
	dayTransactions = [(date && document ? [document netWorthTransactionsOnDate:date] : @[]) retain];
	[tableView reloadData];
	[self updateDayLabel];
}

- (void) updateDayLabel{
	NSDate *date = [graphView selectedDate];
	if( !date ){
		[dayLabel setStringValue:@"Click a day on the graph to see its transactions."];
		[dayLabel setTextColor:[NSColor secondaryLabelColor]];
		return;
	}
	NSDateFormatter *formatter = [[[NSDateFormatter alloc] init] autorelease];
	[formatter setDateStyle:NSDateFormatterFullStyle];
	[formatter setTimeStyle:NSDateFormatterNoStyle];
	int net = [Transaction valueOfTransactions:dayTransactions];
	[dayLabel setStringValue:[NSString stringWithFormat:@"%@ — %lu transaction%@, net change %@",
							  [formatter stringFromDate:date],
							  (unsigned long)[dayTransactions count], [dayTransactions count] == 1 ? @"" : @"s",
							  format(net)]];
	[dayLabel setTextColor:[NSColor labelColor]];
}

- (NSView *) printView{
	return graphView;
}

- (BOOL)validateMenuItem:(NSMenuItem *)menuItem{
	return NO;
}

#pragma mark Graph delegate

- (void) graphView:(NetWorthGraphView *)view didSelectDate:(NSDate *)date{
	[self reloadDayTransactions];
}

- (void) graphViewDidChangeZoom:(NetWorthGraphView *)view{
	[showAllButton setEnabled:[view isZoomed]];
}

#pragma mark Transactions table

- (NSInteger) numberOfRowsInTableView:(NSTableView *)aTableView{
	return [dayTransactions count];
}

- (NSView *) tableView:(NSTableView *)aTableView viewForTableColumn:(NSTableColumn *)column row:(NSInteger)row{
	NSString *identifier = [column identifier];
	NSTextField *field = [aTableView makeViewWithIdentifier:identifier owner:self];
	if( !field ){
		field = [NSTextField labelWithString:@""];
		[field setIdentifier:identifier];
		[field setLineBreakMode:NSLineBreakByTruncatingTail];
	}

	Transaction *t = [dayTransactions objectAtIndex:row];
	NSString *value = @"";
	[field setAlignment:NSTextAlignmentLeft];
	[field setTextColor:[NSColor labelColor]];
	if( [identifier isEqualToString:@"account"] )
		value = t->account;
	else if( [identifier isEqualToString:@"ref"] )
		value = t->ref;
	else if( [identifier isEqualToString:@"payee"] )
		value = t->payee;
	else if( [identifier isEqualToString:@"category"] )
		value = t->category;
	else if( [identifier isEqualToString:@"memo"] )
		value = t->memo;
	else if( [identifier isEqualToString:@"amount"] ){
		value = format(t->cents);
		[field setAlignment:NSTextAlignmentRight];
		if( t->cents < 0 )
			[field setTextColor:[NSColor systemRedColor]];
	}
	[field setStringValue:value ? value : @""];
	return field;
}

@end
