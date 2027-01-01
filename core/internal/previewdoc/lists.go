package previewdoc

import (
	"encoding/xml"
	"strconv"
	"strings"
)

type listLevel struct {
	ordered bool
	start   int
}

// docxNumbering resolves w:numId and w:ilvl to item numbers.
type docxNumbering struct {
	abstract map[string]map[int]listLevel
	nums     map[string]docxNum
	counters map[string]map[int]int
	used     map[string]bool
}

type docxNum struct {
	abstractID string
	starts     map[int]int
}

func parseDocxNumbering(sz *safeZip) *docxNumbering {
	n := &docxNumbering{
		abstract: map[string]map[int]listLevel{},
		nums:     map[string]docxNum{},
		counters: map[string]map[int]int{},
		used:     map[string]bool{},
	}
	data, err := sz.ReadXML("word/numbering.xml")
	if err != nil {
		return n
	}
	dec, err := newSafeXMLDecoder(data)
	if err != nil {
		return n
	}
	var abstractID, numID string
	level, override := 0, 0
	for {
		tok, err := dec.Token()
		if err != nil {
			return n
		}
		if end, ok := tok.(xml.EndElement); ok {
			switch end.Name.Local {
			case "abstractNum":
				abstractID = ""
			case "num":
				numID = ""
			}
			continue
		}
		se, ok := tok.(xml.StartElement)
		if !ok {
			continue
		}
		val := xmlAttr(se, "val")
		switch se.Name.Local {
		case "abstractNum":
			abstractID = xmlAttr(se, "abstractNumId")
			n.abstract[abstractID] = map[int]listLevel{}
		case "lvl":
			level, _ = strconv.Atoi(xmlAttr(se, "ilvl"))
			if abstractID != "" {
				n.abstract[abstractID][level] = listLevel{start: 1}
			}
		case "numFmt":
			if abstractID != "" {
				l := n.abstract[abstractID][level]
				l.ordered = val != "bullet" && val != "none"
				n.abstract[abstractID][level] = l
			}
		case "start":
			if v, err := strconv.Atoi(val); err == nil && abstractID != "" {
				l := n.abstract[abstractID][level]
				l.start = v
				n.abstract[abstractID][level] = l
			}
		case "num":
			numID = xmlAttr(se, "numId")
			n.nums[numID] = docxNum{starts: map[int]int{}}
		case "abstractNumId":
			if numID != "" {
				d := n.nums[numID]
				d.abstractID = val
				n.nums[numID] = d
			}
		case "lvlOverride":
			override, _ = strconv.Atoi(xmlAttr(se, "ilvl"))
		case "startOverride":
			if v, err := strconv.Atoi(val); err == nil && numID != "" {
				n.nums[numID].starts[override] = v
			}
		}
	}
}

// next counts one paragraph. Lists sharing an abstract definition continue each
// other unless they override the start.
func (n *docxNumbering) next(numID string, level int) (int, bool) {
	num := n.nums[numID]
	def := n.abstract[num.abstractID][level]
	counts := n.counters[num.abstractID]
	if counts == nil {
		counts = map[int]int{}
		n.counters[num.abstractID] = counts
	}
	if !n.used[numID] {
		n.used[numID] = true
		for l, start := range num.starts {
			counts[l] = start - 1
		}
	}
	if _, ok := counts[level]; !ok {
		counts[level] = def.start - 1
	}
	counts[level]++
	for l := range counts {
		if l > level {
			delete(counts, l)
		}
	}
	if !def.ordered {
		return 0, false
	}
	return counts[level], true
}

// parseODTListStyles maps a list style to its levels, counted from 0. data is
// content.xml, whose automatic styles win over those in styles.xml.
func parseODTListStyles(sz *safeZip, data []byte) map[string]map[int]listLevel {
	out := map[string]map[int]listLevel{}
	if common, err := sz.ReadXML("styles.xml"); err == nil {
		readODTListStyles(common, out)
	}
	readODTListStyles(data, out)
	return out
}

func readODTListStyles(data []byte, out map[string]map[int]listLevel) {
	dec, err := newSafeXMLDecoder(data)
	if err != nil {
		return
	}
	var levels map[int]listLevel
	for {
		tok, err := dec.Token()
		if err != nil {
			return
		}
		se, ok := tok.(xml.StartElement)
		if !ok {
			continue
		}
		switch se.Name.Local {
		case "body":
			return
		case "list-style":
			levels = map[int]listLevel{}
			out[xmlAttr(se, "name")] = levels
		case "list-level-style-number":
			level, err := strconv.Atoi(xmlAttr(se, "level"))
			if err != nil || levels == nil {
				continue
			}
			start := 1
			if v, err := strconv.Atoi(xmlAttr(se, "start-value")); err == nil {
				start = v
			}
			// An empty num-format draws no number.
			levels[level-1] = listLevel{ordered: xmlAttr(se, "num-format") != "", start: start}
		}
	}
}

// odtListReader flattens text:list. Headings and images close the list read so
// far, so they keep their place; the numbers carry on after them.
type odtListReader struct {
	dec     *xml.Decoder
	styles  map[string]map[int]listLevel
	last    map[string]int
	inline  func() ([]Run, []Block)
	heading func(xml.StartElement)
	add     func(Block) bool
	items   []ListItem
}

func (r *odtListReader) flush() {
	if len(r.items) > 0 {
		r.add(Block{Type: "list", Ordered: r.items[0].Ordered, Items: r.items})
		r.items = nil
	}
}

func (r *odtListReader) read(list xml.StartElement, style string, level int) {
	if name := xmlAttr(list, "style-name"); name != "" {
		style = name
	}
	def := r.styles[style][min(level, 9)]
	number := def.start - 1
	if last, ok := r.last[style]; ok && level == 0 && (xmlAttr(list, "continue-numbering") == "true" || xmlAttr(list, "continue-list") != "") {
		number = last
	}
	itemDepth := min(level, 8)
	// open is true while a paragraph would continue the item already in items.
	open, header := false, false
	depth := 1
	for depth > 0 {
		tok, err := r.dec.Token()
		if err != nil {
			break
		}
		switch v := tok.(type) {
		case xml.StartElement:
			depth++
			switch v.Name.Local {
			case "list-item":
				open, header = false, false
				number++
				if start, err := strconv.Atoi(xmlAttr(v, "start-value")); err == nil {
					number = start
				}
			case "list-header":
				open, header = false, true
			case "p":
				runs, imgs := r.inline()
				depth--
				if strings.TrimSpace(runsPlainText(runs)) != "" {
					if n := len(r.items); open && n > 0 {
						r.items[n-1].Runs = append(append(r.items[n-1].Runs, Run{Text: "\n"}), runs...)
					} else {
						item := ListItem{Depth: itemDepth, Runs: runs}
						if def.ordered && !header {
							item.Ordered, item.Number = true, number
						}
						r.items = append(r.items, item)
						open = true
					}
				}
				for _, img := range imgs {
					r.flush()
					r.add(img)
				}
			case "h":
				r.flush()
				r.heading(v)
				depth--
				open = false
			case "list":
				r.read(v, style, level+1)
				depth--
				open = false
			}
		case xml.EndElement:
			depth--
		}
	}
	if level == 0 {
		r.last[style] = number
	}
}
