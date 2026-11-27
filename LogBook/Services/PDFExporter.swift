import AppKit

// MARK: - PDF Exporter
// Renders flights as an EASA-style logbook PDF (landscape A4) with page/
// brought-forward/cumulative totals and a signature block.

enum SignatureMode: String, CaseIterable, Identifiable {
    case none = "None"
    case typed = "Typed (handwriting font)"
    case image = "From image"
    var id: String { rawValue }
}

struct ExportOptions {
    var title: String = "Flight Log — EASA"
    var rowsPerPage: Int = 20
    var signatureMode: SignatureMode = .typed
    var signatureImage: NSImage? = nil
    var signatureFontName: String = "Snell Roundhand"
    var certifyText: String = "I certify that the entries in this logbook are complete and correct."

    /// Handwriting-style fonts available on macOS for a realistic typed signature.
    static let handwritingFonts = ["Snell Roundhand", "Savoye LET", "SignPainter", "Bradley Hand", "Noteworthy"]
}

enum PDFExporter {

    // Landscape A4 in points.
    private static let pageWidth: CGFloat = 842
    private static let pageHeight: CGFloat = 595
    private static let margin: CGFloat = 24

    private struct Column {
        let title: String
        let weight: CGFloat
        let align: NSTextAlignment
        let value: (Flight) -> String
        let total: ((FlightTotals) -> String)?
    }

    static func makePDF(flights: [Flight], profile: PilotProfile, options: ExportOptions) -> Data {
        let sorted = flights.sorted { $0.date < $1.date }
        let columns = makeColumns()
        let data = NSMutableData()
        var mediaBox = CGRect(x: 0, y: 0, width: pageWidth, height: pageHeight)

        guard let consumer = CGDataConsumer(data: data as CFMutableData),
              let ctx = CGContext(consumer: consumer, mediaBox: &mediaBox, nil)
        else { return Data() }

        let perPage = max(1, options.rowsPerPage)
        let pageCount = max(1, Int(ceil(Double(sorted.count) / Double(perPage))))
        var processed: [Flight] = []

        for page in 0..<pageCount {
            let start = page * perPage
            let end = min(start + perPage, sorted.count)
            let pageFlights = start < sorted.count ? Array(sorted[start..<end]) : []

            let broughtForward = FlightTotals(flights: processed)
            let cumulative = FlightTotals(flights: processed + pageFlights)

            ctx.beginPDFPage(nil)
            let nsctx = NSGraphicsContext(cgContext: ctx, flipped: false)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = nsctx

            drawPage(ctx: ctx,
                     columns: columns,
                     pageFlights: pageFlights,
                     broughtForward: broughtForward,
                     cumulative: cumulative,
                     profile: profile,
                     options: options,
                     pageIndex: page,
                     pageCount: pageCount)

            NSGraphicsContext.restoreGraphicsState()
            ctx.endPDFPage()

            processed.append(contentsOf: pageFlights)
        }

        ctx.closePDF()
        return data as Data
    }

    // MARK: - Page drawing

    private static func drawPage(ctx: CGContext,
                                 columns: [Column],
                                 pageFlights: [Flight],
                                 broughtForward: FlightTotals,
                                 cumulative: FlightTotals,
                                 profile: PilotProfile,
                                 options: ExportOptions,
                                 pageIndex: Int,
                                 pageCount: Int) {

        let contentWidth = pageWidth - 2 * margin
        let totalWeight = columns.reduce(0) { $0 + $1.weight }
        var xs: [CGFloat] = []
        var x = margin
        for col in columns {
            xs.append(x)
            x += contentWidth * col.weight / totalWeight
        }
        xs.append(pageWidth - margin)

        // Header
        drawText(options.title, rect: CGRect(x: margin, y: top(40), width: contentWidth, height: 18),
                 font: .boldSystemFont(ofSize: 13))
        let holder = profile.name.isEmpty ? "—" : profile.name
        let lic = profile.primaryLicense.map { "\($0.type.rawValue)(\($0.category.short)) \($0.number)" } ?? ""
        drawText("Holder: \(holder)    Licence: \(lic)",
                 rect: CGRect(x: margin, y: top(56), width: contentWidth, height: 14),
                 font: .systemFont(ofSize: 9), color: .darkGray)
        drawText("Page \(pageIndex + 1) of \(pageCount)",
                 rect: CGRect(x: margin, y: top(56), width: contentWidth, height: 14),
                 font: .systemFont(ofSize: 9), align: .right, color: .darkGray)

        // Table geometry
        let tableTop: CGFloat = 70
        let headerH: CGFloat = 18
        let rowH: CGFloat = 15
        let bodyTop = tableTop + headerH

        // Column headers
        drawRowBackground(ctx, yTop: tableTop, height: headerH, xs: xs, color: NSColor(white: 0.90, alpha: 1))
        for (i, col) in columns.enumerated() {
            drawText(col.title,
                     rect: CGRect(x: xs[i] + 2, y: top(tableTop + headerH - 3), width: xs[i+1] - xs[i] - 4, height: headerH - 4),
                     font: .boldSystemFont(ofSize: 7), align: col.align)
        }

        // Rows
        for (r, flight) in pageFlights.enumerated() {
            let yTopRow = bodyTop + CGFloat(r) * rowH
            if r % 2 == 1 {
                drawRowBackground(ctx, yTop: yTopRow, height: rowH, xs: xs, color: NSColor(white: 0.97, alpha: 1))
            }
            for (i, col) in columns.enumerated() {
                drawText(col.value(flight),
                         rect: CGRect(x: xs[i] + 2, y: top(yTopRow + rowH - 2), width: xs[i+1] - xs[i] - 4, height: rowH - 3),
                         font: .systemFont(ofSize: 7), align: col.align)
            }
        }

        // Grid box
        let gridBottom = bodyTop + CGFloat(options.rowsPerPage) * rowH
        drawGrid(ctx, xs: xs, yTop: tableTop, yBottom: gridBottom, headerBottom: bodyTop)

        // Totals block
        let pageTotals = FlightTotals(flights: pageFlights)
        let totalsRows: [(String, FlightTotals)] = [
            ("This page", pageTotals),
            ("Brought forward", broughtForward),
            ("Total", cumulative),
        ]
        var ty = gridBottom + 6
        for (label, totals) in totalsRows {
            let bold = label == "Total"
            drawText(label,
                     rect: CGRect(x: xs[0] + 2, y: top(ty + 12), width: contentWidth, height: 11),
                     font: bold ? .boldSystemFont(ofSize: 8) : .systemFont(ofSize: 8))
            for (i, col) in columns.enumerated() {
                guard let totalFn = col.total else { continue }
                drawText(totalFn(totals),
                         rect: CGRect(x: xs[i] + 2, y: top(ty + 12), width: xs[i+1] - xs[i] - 4, height: 11),
                         font: bold ? .boldSystemFont(ofSize: 7) : .systemFont(ofSize: 7), align: col.align)
            }
            ty += 13
        }

        // Signature block (bottom of page)
        drawSignature(ctx: ctx, profile: profile, options: options, contentWidth: contentWidth)
    }

    // MARK: - Signature

    private static func drawSignature(ctx: CGContext, profile: PilotProfile, options: ExportOptions, contentWidth: CGFloat) {
        let blockTop = pageHeight - margin - 56   // 56pt tall block from bottom

        drawText(options.certifyText,
                 rect: CGRect(x: margin, y: pageHeight - blockTop - 12, width: contentWidth, height: 12),
                 font: .systemFont(ofSize: 8), color: .darkGray)

        // Signature box (right side)
        let boxW: CGFloat = 200, boxH: CGFloat = 36
        let boxX = pageWidth - margin - boxW
        let boxY = margin + 14   // from bottom
        ctx.setStrokeColor(NSColor.lightGray.cgColor)
        ctx.setLineWidth(0.5)
        ctx.stroke(CGRect(x: boxX, y: boxY, width: boxW, height: boxH))

        switch options.signatureMode {
        case .none:
            break
        case .typed:
            let font = NSFont(name: options.signatureFontName, size: 26) ?? .systemFont(ofSize: 20)
            let rect = CGRect(x: boxX + 6, y: boxY + 2, width: boxW - 12, height: boxH - 6)
            (profile.name as NSString).draw(in: rect, withAttributes: [.font: font, .foregroundColor: NSColor.black])
        case .image:
            if let img = options.signatureImage {
                let target = aspectFit(imageSize: img.size, in: CGRect(x: boxX + 6, y: boxY + 3, width: boxW - 12, height: boxH - 6))
                img.draw(in: target)
            }
        }

        drawText("Pilot's signature",
                 rect: CGRect(x: boxX, y: boxY - 12, width: boxW, height: 10),
                 font: .systemFont(ofSize: 7), align: .center, color: .gray)

        let df = DateFormatter(); df.dateStyle = .medium
        drawText("Name: \(profile.name)      Date: \(df.string(from: Date()))",
                 rect: CGRect(x: margin, y: boxY, width: contentWidth - boxW - 20, height: 12),
                 font: .systemFont(ofSize: 8))
    }

    // MARK: - Columns

    private static func makeColumns() -> [Column] {
        func hm(_ v: Double) -> String { v > 0 ? v.hoursMinutes : "" }
        return [
            Column(title: "Date", weight: 1.2, align: .left,
                   value: { df.string(from: $0.date) }, total: nil),
            Column(title: "From", weight: 0.8, align: .left, value: { $0.departurePlace }, total: nil),
            Column(title: "To", weight: 0.8, align: .left, value: { $0.arrivalPlace }, total: nil),
            Column(title: "Type", weight: 0.8, align: .left, value: { $0.aircraftType }, total: nil),
            Column(title: "Reg", weight: 1.0, align: .left, value: { $0.aircraftRegistration }, total: nil),
            Column(title: "SE", weight: 0.7, align: .right, value: { hm($0.seSinglePilotTime) }, total: { hm($0.seSinglePilotTime) }),
            Column(title: "ME", weight: 0.7, align: .right, value: { hm($0.meSinglePilotTime) }, total: { hm($0.meSinglePilotTime) }),
            Column(title: "MP", weight: 0.7, align: .right, value: { hm($0.multiPilotTime) }, total: { hm($0.multiPilotTime) }),
            Column(title: "Total", weight: 0.8, align: .right, value: { hm($0.totalFlightTime) }, total: { hm($0.totalFlightTime) }),
            Column(title: "Night", weight: 0.7, align: .right, value: { hm($0.nightTime) }, total: { hm($0.nightTime) }),
            Column(title: "IFR", weight: 0.7, align: .right, value: { hm($0.ifrTime) }, total: { hm($0.ifrTime) }),
            Column(title: "PIC", weight: 0.7, align: .right, value: { hm($0.picTime) }, total: { hm($0.picTime) }),
            Column(title: "Co", weight: 0.7, align: .right, value: { hm($0.coPilotTime) }, total: { hm($0.coPilotTime) }),
            Column(title: "Dual", weight: 0.7, align: .right, value: { hm($0.dualTime) }, total: { hm($0.dualTime) }),
            Column(title: "Inst", weight: 0.7, align: .right, value: { hm($0.instructorTime) }, total: { hm($0.instructorTime) }),
            Column(title: "Sim", weight: 0.7, align: .right, value: { hm($0.fstdTime) }, total: { hm($0.fstdTime) }),
            Column(title: "Ldg", weight: 0.7, align: .center,
                   value: { ldg($0.dayLandings, $0.nightLandings) },
                   total: { "\($0.dayLandings)/\($0.nightLandings)" }),
            Column(title: "PIC Name", weight: 1.4, align: .left, value: { $0.picName }, total: nil),
            Column(title: "Remarks", weight: 1.7, align: .left, value: { $0.remarks }, total: nil),
        ]
    }

    private static func ldg(_ d: Int, _ n: Int) -> String {
        if d == 0 && n == 0 { return "" }
        return "\(d)/\(n)"
    }

    // MARK: - Drawing helpers

    /// Converts a "distance from top" to a CG y origin for a 0-height anchor.
    private static func top(_ fromTop: CGFloat) -> CGFloat { pageHeight - fromTop }

    private static func drawText(_ s: String, rect: CGRect, font: NSFont,
                                 align: NSTextAlignment = .left, color: NSColor = .black) {
        guard !s.isEmpty else { return }
        let p = NSMutableParagraphStyle()
        p.alignment = align
        p.lineBreakMode = .byTruncatingTail
        (s as NSString).draw(in: rect, withAttributes: [
            .font: font, .paragraphStyle: p, .foregroundColor: color
        ])
    }

    private static func drawRowBackground(_ ctx: CGContext, yTop: CGFloat, height: CGFloat, xs: [CGFloat], color: NSColor) {
        ctx.setFillColorIfPossible(color)
        ctx.fill(CGRect(x: xs.first ?? margin, y: top(yTop + height), width: (xs.last ?? pageWidth) - (xs.first ?? margin), height: height))
    }

    private static func drawGrid(_ ctx: CGContext, xs: [CGFloat], yTop: CGFloat, yBottom: CGFloat, headerBottom: CGFloat) {
        ctx.setStrokeColor(NSColor(white: 0.8, alpha: 1).cgColor)
        ctx.setLineWidth(0.4)
        // Verticals
        for x in xs {
            ctx.move(to: CGPoint(x: x, y: top(yTop)))
            ctx.addLine(to: CGPoint(x: x, y: top(yBottom)))
        }
        // Outer + header separator
        ctx.move(to: CGPoint(x: xs.first ?? margin, y: top(yTop))); ctx.addLine(to: CGPoint(x: xs.last ?? pageWidth, y: top(yTop)))
        ctx.move(to: CGPoint(x: xs.first ?? margin, y: top(headerBottom))); ctx.addLine(to: CGPoint(x: xs.last ?? pageWidth, y: top(headerBottom)))
        ctx.move(to: CGPoint(x: xs.first ?? margin, y: top(yBottom))); ctx.addLine(to: CGPoint(x: xs.last ?? pageWidth, y: top(yBottom)))
        ctx.strokePath()
    }

    private static func aspectFit(imageSize: NSSize, in rect: CGRect) -> CGRect {
        guard imageSize.width > 0, imageSize.height > 0 else { return rect }
        let scale = min(rect.width / imageSize.width, rect.height / imageSize.height)
        let w = imageSize.width * scale, h = imageSize.height * scale
        return CGRect(x: rect.midX - w / 2, y: rect.midY - h / 2, width: w, height: h)
    }

    private static let df: DateFormatter = {
        let d = DateFormatter()
        d.locale = Locale(identifier: "en_US_POSIX")
        d.dateFormat = "dd/MM/yyyy"
        return d
    }()
}

private extension CGContext {
    func setFillColorIfPossible(_ color: NSColor) {
        if let c = color.usingColorSpace(.deviceRGB)?.cgColor { setFillColor(c) }
    }
}
