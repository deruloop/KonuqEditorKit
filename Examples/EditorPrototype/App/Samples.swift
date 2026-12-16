import UIKit
import KonuqEditorKit

enum Samples {
	static var initial: String {
		let arguments = ProcessInfo.processInfo.arguments
		if arguments.contains("--long") { return long }
		if arguments.contains("--empty") { return "" }
		if arguments.contains("--table") { return "Before\n| City | Nights |\n| --- | --- |\n| Kyoto | 4 |\nAfter" }
		if arguments.contains("--grid") { return "Before\n| A | B | C | D |\n| --- | --- | --- | --- |\n| a1 | b1 | c1 | d1 |\n| a2 | b2 | c2 | d2 |\n| a3 | b3 | c3 | d3 |\nAfter" }
		if arguments.contains("--code") { return "```python\ndef hi(name):\n    return \"hi \" + name  # greets\n```\nAfter\n```\nplain\n```" }
		return note
	}

	static let place = EditorLocationLink.Place(name: "Fushimi Inari", latitude: 34.9671, longitude: 135.7727, area: "Kyoto", tintHex: "B5563C")

	static var note: String {
		"""
		# Two weeks in Japan
		Notes for the trip, written as one text. Press / on an empty line for blocks, drag the dots beside a line to move it, or tap them for more.
		## Kyoto
		Start early at \(EditorLocationLink.markdown(for: place)) and walk up **before eight**, when the path is *almost empty*. More under #travel and #kyoto, and on [the city's site](https://kyoto.travel).
		- [x] Book the ryokan
		- [ ] Buy the rail pass
		- [ ] Reserve the tea house
		A carousel is one block: drag its corner to resize it, plus adds photos, the cross removes one.
		![The path at dawn](\(photo(0))) ![The river](\(photo(1))) ![](\(photo(2)))
		This block has two lines,\\
		made with Shift Return.
		## Budget
		| Item | Nights | Cost |
		| --- | --- | --- |
		| Ryokan in Kyoto | 4 | 620 |
		| Hotel in Tokyo, near the station | 6 | 840 |
		| Rail pass | | 310 |
		Text goes on right after the table.
		1. Land in Osaka
		2. Train to Kyoto
		    - Window seat on the left
		    - Lunch box at the station
		3. Tokyo for the last week
		> The quieter the place, the longer we stay.
		```swift
		// What the trip costs, in euros
		func total(nights: Int, price: Double) -> String {
		    let sum = Double(nights) * price
		    return "\\(sum) EUR"
		}
		```
		---
		Last line.
		"""
	}

	/// A long note, to see whether typing and scrolling stay quick: 3,000 paragraphs.
	static var long: String {
		var lines = ["# A long note"]
		for i in 1...750 {
			lines.append("## Day \(i)")
			lines.append("Walked through the old town with **no plan**, then lunch by the river. The #travel notes for day \(i) are longer than usual because it rained and there was time to write.")
			lines.append("- [ ] Something to remember from day \(i)")
			lines.append("- A bullet with a [link](https://konuq.app/\(i))")
		}
		lines.insert("| Place | Days |\n| --- | --- |\n| Kyoto | 4 |\n| Tokyo | 6 |", at: 1500)
		return lines.joined(separator: "\n")
	}

	/// Drawn rather than bundled, so the sample needs no picture files.
	static func photo(_ index: Int) -> String {
		let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("sample-\(index).jpg")
		if !FileManager.default.fileExists(atPath: url.path) {
			let size = index == 0 ? CGSize(width: 1500, height: 900) : CGSize(width: 1200, height: 1200)
			let skies: [(UIColor, UIColor, UIColor)] = [
				(.init(red: 0.98, green: 0.74, blue: 0.55, alpha: 1), .init(red: 0.47, green: 0.55, blue: 0.72, alpha: 1), .init(red: 0.20, green: 0.29, blue: 0.24, alpha: 1)),
				(.init(red: 0.72, green: 0.86, blue: 0.93, alpha: 1), .init(red: 0.36, green: 0.60, blue: 0.74, alpha: 1), .init(red: 0.25, green: 0.42, blue: 0.30, alpha: 1)),
				(.init(red: 0.95, green: 0.60, blue: 0.48, alpha: 1), .init(red: 0.42, green: 0.25, blue: 0.40, alpha: 1), .init(red: 0.18, green: 0.14, blue: 0.22, alpha: 1))
			]
			let (low, high, hill) = skies[index % skies.count]
			let image = UIGraphicsImageRenderer(size: size).image { context in
				let gradient = CGGradient(colorsSpace: nil, colors: [high.cgColor, low.cgColor] as CFArray, locations: [0, 0.75])!
				context.cgContext.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: size.height), options: .drawsAfterEndLocation)
				UIColor.white.withAlphaComponent(0.85).setFill()
				UIBezierPath(ovalIn: CGRect(x: size.width * 0.66, y: size.height * 0.22, width: 130, height: 130)).fill()
				for layer in 0..<3 {
					hill.withAlphaComponent(0.4 + CGFloat(layer) * 0.3).setFill()
					let path = UIBezierPath()
					path.move(to: CGPoint(x: 0, y: size.height))
					for x in stride(from: CGFloat(0), through: size.width, by: 20) {
						let wave = sin(x / (210 - CGFloat(layer) * 40) + CGFloat(layer * 2 + index)) * 60
						path.addLine(to: CGPoint(x: x, y: size.height * (0.62 + CGFloat(layer) * 0.12) + wave))
					}
					path.addLine(to: CGPoint(x: size.width, y: size.height))
					path.fill()
				}
			}
			try? image.jpegData(compressionQuality: 0.85)?.write(to: url)
		}
		return url.path
	}
}
