// The journey of picking a band: the row highlights, its editor opens and the scroll reaches it.
package tests

import goui ".."
import "../thor/headless"
import "core:fmt"
import "core:strings"
import "core:testing"
import "core:time"

@(test)
pressing_a_band_row_chooses_it_and_shows_its_editor :: proc(t: ^testing.T) {
	open_panel()
	defer close_panel()

	for index in 0..<5 do goui.add_band(&goui.config, .Headphone, goui.new_band(1000 + f64(index) * 500, 3))
	goui.add_band(&goui.config, .Ear, goui.new_band(8905, -20))
	goui.state.tab = "tune"

	row := headless.find("band_0_0")
	testing.expect(t, row != nil, "the band row is not in the tree")

	headless.click("band_0_0")
	tree := headless.tree()

	testing.expect(t, strings.contains(tree, "toggle \"Solo\""), tree)
	testing.expect(t, strings.contains(tree, "button \"Delete\""), tree)
	testing.expect(t, strings.contains(tree, "text \"1000 Hz\""), tree)

	headless.wait(300 * time.Millisecond)

	scroller := headless.find("tab_content")
	testing.expect(t, scroller != nil, "the tab content box is missing")
	fmt.printfln("scroll %f of max %f", scroller.scroll, scroller.content_size.y - scroller.size.y)
	testing.expect(t, scroller.scroll > 0, "the view did not scroll to the chosen band's box")

	_ = headless.snapshot("/tmp/goui-tune-editor.png")
}
