extends RefCounted
class_name RocoEdgeCatalogLines


## The 商城 and the 集市 cards share one set of time, price and VIP lines. Both windows read
## the same card base; only "which line is drawn when" is each window's own rule, so the
## pure value part lives here.
const HUGE_SPAN := 90 * 24 * 60 * 60


## `Date.fullYear`/`month`/`date`. A time the server did not send is left blank rather than
## drawn as 1970.
static func stamp(seconds: int) -> String:
	if seconds <= 0:
		return ""
	var parts := Time.get_datetime_dict_from_unix_time(
		seconds + int(Time.get_time_zone_from_system().bias) * 60)
	return "%d年%d月%d日" % [int(parts["year"]), int(parts["month"]), int(parts["day"])]


static func span_line(end: int, now: int) -> String:
	# A countdown needs both the server's clock and an actual end time. Missing either leaves the
	# line blank instead of drawing a span computed from the local machine clock.
	if now <= 0 or end <= 0:
		return ""
	var time := end - now
	if time < 0:
		time = 0
	return "距离结束：%d天%d小时" % [time / (60 * 60 * 24), time % (60 * 60 * 24) / 3600]


static func countdown_line(card: RocoEdgeCatalogCard, now: int) -> String:
	if now <= 0:
		return ""
	var shown := card.presentation()
	if shown.end - shown.begin >= HUGE_SPAN:
		return ""
	return span_line(shown.end, now)


static func tip_time_line(card: RocoEdgeCatalogCard) -> String:
	var shown := card.presentation()
	if shown.end - shown.begin >= HUGE_SPAN:
		return "暂不下架"
	# A leg that has no begin -- a skin -- says only when it ends rather than standing a 1970 in
	# front of the date.
	var begin := stamp(shown.begin)
	var end := stamp(shown.end)
	if begin.is_empty():
		return end
	if end.is_empty():
		return begin
	return "%s至\n%s" % [begin, end]


static func price_line(card: RocoEdgeCatalogCard) -> String:
	if not card.presentation().show_price:
		return ""
	var price := card.price()
	return "" if price == null else "售价:%d" % price.normal()


static func vip_line(card: RocoEdgeCatalogCard) -> String:
	var price := card.price()
	if price == null or not price.has_vip():
		return ""
	return "VIP:%d" % price.vip()
