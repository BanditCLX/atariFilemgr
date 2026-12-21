// AtariSTImageDecoder.swift — AtariFileMgr
// Utility to decode classic Atari ST graphics formats into modern CGImage objects.

import Foundation
import CoreGraphics
import AppKit

public struct DecodedAtariSTImage {
    public let cgImage: CGImage
    public let formatName: String
    public let resolutionText: String
    public let palette: [UInt32] // 32-bit ARGB values
}

public final class AtariSTImageDecoder {

    // MARK: - STE/ST Color Decoding Helper

    /// Decodes a 16-bit Atari ST/STE color word into a 32-bit ARGB UInt32 pixel value.
    public static func decodeAtariColor(_ word: UInt16) -> UInt32 {
        // Red channel
        let rMsbs = UInt32((word >> 8) & 0x07)
        let rLsb = UInt32((word >> 11) & 0x01)
        let rVal = (rMsbs << 1) | rLsb
        let r = rVal * 17 // scale 0-15 to 0-255

        // Green channel
        let gMsbs = UInt32((word >> 4) & 0x07)
        let gLsb = UInt32((word >> 7) & 0x01)
        let gVal = (gMsbs << 1) | gLsb
        let g = gVal * 17

        // Blue channel
        let bMsbs = UInt32(word & 0x07)
        let bLsb = UInt32((word >> 3) & 0x01)
        let bVal = (bMsbs << 1) | bLsb
        let b = bVal * 17

        // Return ARGB format: Alpha is fully opaque (0xFF)
        return (0xFF << 24) | (r << 16) | (g << 8) | b
    }

    // MARK: - Decompression Helpers

    /// Decompresses standard PackBits (RLE) compressed data.
    public static func decompressPackBits(from data: Data, offset: Int, expectedSize: Int) -> Data {
        var output = Data()
        output.reserveCapacity(expectedSize)
        var i = offset
        while i < data.count && output.count < expectedSize {
            let cmd = Int8(bitPattern: data[i])
            i += 1
            if cmd >= 0 {
                // Copy cmd + 1 bytes literally
                let count = Int(cmd) + 1
                let copyCount = min(count, expectedSize - output.count)
                if i + copyCount <= data.count {
                    output.append(data[i..<(i + copyCount)])
                    i += copyCount
                } else {
                    break
                }
            } else if cmd != -128 {
                // Repeat next byte -cmd + 1 times
                let count = -Int(cmd) + 1
                if i < data.count {
                    let byte = data[i]
                    i += 1
                    let repeatCount = min(count, expectedSize - output.count)
                    output.append(contentsOf: repeatElement(byte, count: repeatCount))
                } else {
                    break
                }
            }
        }
        return output
    }

    /// Decompresses STAD RLE compressed data.
    public static func decompressSTAD(from data: Data, idByte: UInt8, packByte: UInt8, specialByte: UInt8, expectedSize: Int) -> Data {
        var output = Data()
        output.reserveCapacity(expectedSize)
        var i = 7 // STAD header is 7 bytes
        while i < data.count && output.count < expectedSize {
            let byte = data[i]
            i += 1
            if byte == idByte {
                if i < data.count {
                    let n = data[i]
                    i += 1
                    let repeatCount = min(Int(n) + 1, expectedSize - output.count)
                    output.append(contentsOf: repeatElement(packByte, count: repeatCount))
                }
            } else if byte == specialByte {
                if i + 1 < data.count {
                    let d = data[i]
                    let n = data[i + 1]
                    i += 2
                    let repeatCount = min(Int(n) + 1, expectedSize - output.count)
                    output.append(contentsOf: repeatElement(d, count: repeatCount))
                }
            } else {
                output.append(byte)
            }
        }
        return output
    }

    // MARK: - Main Entry Point

    /// Decodes an Atari ST graphics file from binary data.
    /// Supports: DEGAS (.PI1/2/3), DEGAS Elite (.PC1/2/3), NEOchrome (.NEO), STAD (.PAC), Spectrum 512 (.SPU/.SPC), PhotoChrome (.PCS), and packed images via rg-pack.
    public static func decode(data: Data, filename: String) -> DecodedAtariSTImage? {
        var targetData = data
        if let unpacked = RGPackService.shared.unpackIfPacked(data: data) {
            targetData = unpacked.data
        }

        let ext = (filename as NSString).pathExtension.lowercased()

        if ext == "pi1" || ext == "pi2" || ext == "pi3" {
            return decodeDegas(data: targetData)
        }
        if ext == "pc1" || ext == "pc2" || ext == "pc3" {
            return decodeDegasElite(data: targetData)
        }
        if ext == "neo" {
            return decodeNeochrome(data: targetData)
        }
        if ext == "pac" || targetData.starts(with: [112, 77, 56, 53]) || targetData.starts(with: [112, 77, 56, 54]) { // "pM85" or "pM86"
            return decodeSTAD(data: targetData)
        }
        if ext == "spu" {
            return decodeSpectrum512SPU(data: targetData)
        }
        if ext == "spc" {
            return decodeSpectrum512SPC(data: targetData)
        }
        if ext == "pcs" {
            return decodePhotoChromePCS(data: targetData)
        }

        // Standard modern graphic formats (PNG, JPG, GIF, BMP, TIFF, WebP, etc.)
        if ["png", "jpg", "jpeg", "gif", "bmp", "tiff", "tif", "webp", "icns"].contains(ext) ||
           targetData.starts(with: [0x89, 0x50, 0x4E, 0x47]) || // PNG
           targetData.starts(with: [0xFF, 0xD8]) || // JPEG
           targetData.starts(with: [0x47, 0x49, 0x46]) || // GIF
           targetData.starts(with: [0x42, 0x4D]) { // BMP
            if let nsImage = NSImage(data: targetData),
               let cgImage = nsImage.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                let fmtName = ext.isEmpty ? "Image" : ext.uppercased()
                return DecodedAtariSTImage(
                    cgImage: cgImage,
                    formatName: "\(fmtName) Graphics",
                    resolutionText: "\(cgImage.width) × \(cgImage.height)",
                    palette: []
                )
            }
        }

        // Fallback detection by size or signature
        if targetData.count == 32034 {
            return decodeDegas(data: targetData)
        }
        if targetData.count == 51104 {
            return decodeSpectrum512SPU(data: targetData)
        }
        if targetData.starts(with: [112, 77, 56, 53]) || targetData.starts(with: [112, 77, 56, 54]) {
            return decodeSTAD(data: targetData)
        }
        if targetData.count >= 12 && targetData.readUInt16BE(at: 0) == 0x5350 {
            return decodeSpectrum512SPC(data: targetData)
        }
        if targetData.count >= 6 && targetData.readUInt16BE(at: 0) == 0x0140 && targetData.readUInt16BE(at: 2) == 0x00C8 {
            return decodePhotoChromePCS(data: targetData)
        }

        // Fallback: use rg-pack picture codecs (Tiny Stuff, Crack Art, GEM Paint, IFF-ILBM, etc.)
        if let info = RGPackService.shared.inspect(data: targetData),
           info.kind == .picture,
           let unpackedPic = RGPackService.shared.unpackPicture(data: targetData) {
            if unpackedPic.count == 32034 {
                return decodeDegas(data: unpackedPic)
            }
            if unpackedPic.count == 51104 {
                return decodeSpectrum512SPU(data: unpackedPic)
            }
            if let nsImage = NSImage(data: unpackedPic),
               let cgImage = nsImage.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                return DecodedAtariSTImage(
                    cgImage: cgImage,
                    formatName: info.displayName,
                    resolutionText: "\(cgImage.width) × \(cgImage.height)",
                    palette: []
                )
            }
        }

        return nil
    }

    // MARK: - Format Decoders

    /// Decodes uncompressed DEGAS files.
    private static func decodeDegas(data: Data) -> DecodedAtariSTImage? {
        guard data.count >= 34 + 32000 else { return nil }
        let resolution = Int(data.readUInt16BE(at: 0))

        var palette = [UInt32]()
        for i in 0..<16 {
            let word = data.readUInt16BE(at: 2 + (i * 2))
            palette.append(decodeAtariColor(word))
        }

        let screenData = data.subdata(in: 34..<34+32000)
        guard let cgImg = decodePlanarScreen(data: screenData, resolution: resolution, palette: palette) else { return nil }

        let resText: String
        let paletteSlice: [UInt32]
        switch resolution {
        case 0: resText = "320x200 (16 colors)"; paletteSlice = palette
        case 1: resText = "640x200 (4 colors)"; paletteSlice = Array(palette.prefix(4))
        case 2: resText = "640x400 (Monochrome)"; paletteSlice = [0xFFFFFFFF, 0xFF000000]
        default: resText = "Unknown resolution"; paletteSlice = []
        }

        return DecodedAtariSTImage(
            cgImage: cgImg,
            formatName: "DEGAS uncompressed",
            resolutionText: resText,
            palette: paletteSlice
        )
    }

    /// Decodes compressed DEGAS Elite files.
    private static func decodeDegasElite(data: Data) -> DecodedAtariSTImage? {
        guard data.count >= 34 else { return nil }
        let resolution = Int(data.readUInt16BE(at: 0))

        var palette = [UInt32]()
        for i in 0..<16 {
            let word = data.readUInt16BE(at: 2 + (i * 2))
            palette.append(decodeAtariColor(word))
        }

        let decompressed = decompressPackBits(from: data, offset: 34, expectedSize: 32000)
        guard decompressed.count == 32000 else { return nil }

        guard let cgImg = decodePlanarScreen(data: decompressed, resolution: resolution, palette: palette) else { return nil }

        let resText: String
        let paletteSlice: [UInt32]
        switch resolution {
        case 0: resText = "320x200 (16 colors)"; paletteSlice = palette
        case 1: resText = "640x200 (4 colors)"; paletteSlice = Array(palette.prefix(4))
        case 2: resText = "640x400 (Monochrome)"; paletteSlice = [0xFFFFFFFF, 0xFF000000]
        default: resText = "Unknown resolution"; paletteSlice = []
        }

        return DecodedAtariSTImage(
            cgImage: cgImg,
            formatName: "DEGAS Elite compressed",
            resolutionText: resText,
            palette: paletteSlice
        )
    }

    /// Decodes NEOchrome files.
    private static func decodeNeochrome(data: Data) -> DecodedAtariSTImage? {
        guard data.count >= 128 + 32000 else { return nil }
        let resolution = Int(data.readUInt16BE(at: 2))

        var palette = [UInt32]()
        for i in 0..<16 {
            let word = data.readUInt16BE(at: 4 + (i * 2))
            palette.append(decodeAtariColor(word))
        }

        let screenData = data.subdata(in: 128..<128+32000)
        guard let cgImg = decodePlanarScreen(data: screenData, resolution: resolution, palette: palette) else { return nil }

        let resText: String
        let paletteSlice: [UInt32]
        switch resolution {
        case 0: resText = "320x200 (16 colors)"; paletteSlice = palette
        case 1: resText = "640x200 (4 colors)"; paletteSlice = Array(palette.prefix(4))
        case 2: resText = "640x400 (Monochrome)"; paletteSlice = [0xFFFFFFFF, 0xFF000000]
        default: resText = "Unknown resolution"; paletteSlice = []
        }

        return DecodedAtariSTImage(
            cgImage: cgImg,
            formatName: "NEOchrome",
            resolutionText: resText,
            palette: paletteSlice
        )
    }

    /// Decodes STAD (.PAC) files.
    private static func decodeSTAD(data: Data) -> DecodedAtariSTImage? {
        guard data.count >= 7 else { return nil }
        let signature = data.readASCIIString(at: 0, length: 4)
        guard signature == "pM85" || signature == "pM86" else { return nil }

        let idByte = data.readUInt8(at: 4)
        let packByte = data.readUInt8(at: 5)
        let specialByte = data.readUInt8(at: 6)

        let decompressed = decompressSTAD(from: data, idByte: idByte, packByte: packByte, specialByte: specialByte, expectedSize: 32000)
        guard decompressed.count == 32000 else { return nil }

        let formatText = signature == "pM85" ? "STAD horizontally packed" : "STAD vertically packed"

        if signature == "pM85" {
            guard let cgImg = decodePlanarScreen(data: decompressed, resolution: 2, palette: [0xFFFFFFFF, 0xFF000000]) else { return nil }
            return DecodedAtariSTImage(
                cgImage: cgImg,
                formatName: formatText,
                resolutionText: "640x400 (Monochrome)",
                palette: [0xFFFFFFFF, 0xFF000000]
            )
        } else {
            var pixels = [UInt32](repeating: 0xFFFFFFFF, count: 640 * 400)
            for b in 0..<4000 {
                let blockY = b % 50
                let blockX = b / 50
                for ly in 0..<8 {
                    let byteVal = decompressed[b * 8 + ly]
                    for px in 0..<8 {
                        let bit = (byteVal >> (7 - px)) & 1
                        let screenX = blockX * 8 + px
                        let screenY = blockY * 8 + ly
                        let color: UInt32 = (bit == 0) ? 0xFFFFFFFF : 0xFF000000
                        pixels[screenY * 640 + screenX] = color
                    }
                }
            }
            guard let cgImg = makeCGImage(width: 640, height: 400, pixels: pixels) else { return nil }
            return DecodedAtariSTImage(
                cgImage: cgImg,
                formatName: formatText,
                resolutionText: "640x400 (Monochrome)",
                palette: [0xFFFFFFFF, 0xFF000000]
            )
        }
    }

    /// Decodes uncompressed Spectrum 512 (.SPU) files.
    private static func decodeSpectrum512SPU(data: Data) -> DecodedAtariSTImage? {
        guard data.count >= 160 + 31840 + 19104 else { return nil }
        
        let screenOffset = 160
        let paletteOffset = 160 + 31840
        
        var pixels = [UInt32](repeating: 0xFF000000, count: 320 * 199)
        var previewPalette = [UInt32]() // Grab first scanline's palette for visual info in UI
        
        for y in 0..<199 {
            var scanlinePalette = [UInt32]()
            scanlinePalette.reserveCapacity(48)
            let linePaletteOffset = paletteOffset + y * 96
            for i in 0..<48 {
                let word = data.readUInt16BE(at: linePaletteOffset + (i * 2))
                let color = decodeAtariColor(word)
                scanlinePalette.append(color)
                if y == 100 && i < 16 { // Grab 16 colors from middle scanline for preview palette
                    previewPalette.append(color)
                }
            }
            
            let lineScreenOffset = screenOffset + y * 160
            for group in 0..<20 {
                let groupOffset = lineScreenOffset + group * 8
                let w0 = data.readUInt16BE(at: groupOffset)
                let w1 = data.readUInt16BE(at: groupOffset + 2)
                let w2 = data.readUInt16BE(at: groupOffset + 4)
                let w3 = data.readUInt16BE(at: groupOffset + 6)
                
                for p in 0..<16 {
                    let shift = 15 - p
                    let b0 = Int((w0 >> shift) & 1)
                    let b1 = Int((w1 >> shift) & 1)
                    let b2 = Int((w2 >> shift) & 1)
                    let b3 = Int((w3 >> shift) & 1)
                    let c = (b3 << 3) | (b2 << 2) | (b1 << 1) | b0
                    
                    let screenX = group * 16 + p
                    let paletteIdx = findIndex(x: screenX, c: c)
                    pixels[y * 320 + screenX] = scanlinePalette[paletteIdx]
                }
            }
        }
        
        guard let cgImg = makeCGImage(width: 320, height: 199, pixels: pixels) else { return nil }
        
        return DecodedAtariSTImage(
            cgImage: cgImg,
            formatName: "Spectrum 512 SPU",
            resolutionText: "320x199 (48 colors per scanline, 512 total)",
            palette: previewPalette.isEmpty ? Array(repeating: 0xFF000000, count: 16) : previewPalette
        )
    }

    private static func findIndex(x: Int, c: Int) -> Int {
        var x1 = 10 * c
        if (c & 1) != 0 {
            x1 = x1 - 5
        } else {
            x1 = x1 + 1
        }
        if x >= x1 && x < x1 + 160 {
            return c + 16
        } else if x >= x1 + 160 {
            return c + 32
        }
        return c
    }

    // MARK: - Spectrum 512 SPC Decoder

    private static func decodeSpectrum512SPC(data: Data) -> DecodedAtariSTImage? {
        guard data.count >= 12 else { return nil }
        
        let magic = data.readUInt16BE(at: 0)
        guard magic == 0x5350 else { return nil } // "SP"
        
        let dataLen = Int(data.readUInt32BE(at: 4))
        let colorLen = Int(data.readUInt32BE(at: 8))
        
        guard data.count >= 12 + dataLen + colorLen else { return nil }
        
        let compressedData = data.subdata(in: 12..<12+dataLen)
        let compressedColor = data.subdata(in: 12+dataLen..<12+dataLen+colorLen)
        
        // Decompress screen data (RLE)
        let decompressedData = decompressSPCRLE(data: compressedData, expectedSize: 31840)
        guard decompressedData.count == 31840 else { return nil }
        
        // Decompress palette data (bit vector)
        let decompressedColor = decompressSPCColor(data: compressedColor, expectedPalettes: 597)
        guard decompressedColor.count == 19104 else { return nil }
        
        // Re-map RLE data to standard planar layout using DoChar formula
        var mappedScreen = Data(repeating: 0x00, count: 32000)
        for n in 0..<31840 {
            let val = decompressedData[n]
            let plane = n / 7960
            let m = n % 7960
            let i = 160 + 2 * plane + 8 * (m / 2) + (m & 1)
            mappedScreen[i] = val
        }
        
        // Synthesize SPU layout: 32000 bytes mapped screen (includes 160 bytes padding) + 19104 bytes palette
        var spuData = Data()
        spuData.reserveCapacity(32000 + 19104)
        spuData.append(mappedScreen)
        spuData.append(decompressedColor)
        
        return decodeSpectrum512SPU(data: spuData)
    }

    private static func decompressSPCRLE(data: Data, expectedSize: Int) -> Data {
        var output = Data()
        output.reserveCapacity(expectedSize)
        var i = 0
        while i < data.count && output.count < expectedSize {
            let x = Int8(bitPattern: data[i])
            i += 1
            if x >= 0 {
                let count = Int(x) + 1
                let copyCount = min(count, expectedSize - output.count)
                if i + copyCount <= data.count {
                    output.append(data[i ..< i + copyCount])
                    i += copyCount
                } else {
                    break
                }
            } else {
                let count = -Int(x) + 2
                if i < data.count {
                    let val = data[i]
                    i += 1
                    let repeatCount = min(count, expectedSize - output.count)
                    output.append(contentsOf: repeatElement(val, count: repeatCount))
                } else {
                    break
                }
            }
        }
        return output
    }

    private static func decompressSPCColor(data: Data, expectedPalettes: Int) -> Data {
        var output = Data()
        output.reserveCapacity(expectedPalettes * 32)
        var i = 0
        
        for _ in 0 ..< expectedPalettes {
            guard i + 2 <= data.count else { break }
            let bitVector = (UInt16(data[i]) << 8) | UInt16(data[i+1])
            i += 2
            
            var palette = [UInt16](repeating: 0, count: 16)
            for entry in 0 ..< 15 {
                if (bitVector & (1 << entry)) != 0 {
                    guard i + 2 <= data.count else { break }
                    let colorWord = (UInt16(data[i]) << 8) | UInt16(data[i+1])
                    i += 2
                    palette[entry] = colorWord
                } else {
                    palette[entry] = 0
                }
            }
            palette[15] = 0
            
            for entry in 0 ..< 16 {
                let word = palette[entry]
                output.append(UInt8(word >> 8))
                output.append(UInt8(word & 0xFF))
            }
        }
        return output
    }

    // MARK: - PhotoChrome PCS Decoder

    private static func decodePhotoChromePCS(data: Data) -> DecodedAtariSTImage? {
        guard data.count >= 6 else { return nil }
        
        let width = Int(data.readUInt16BE(at: 0))
        let height = Int(data.readUInt16BE(at: 2))
        let screenMode = data.readUInt8(at: 4)
        
        guard width == 320 && height == 200 else { return nil }
        
        var offset = 6
        
        // Decompress screen 1
        guard let screen1 = decompressPCSScreen(data: data, offset: &offset, expectedSize: 32000) else { return nil }
        
        // Decompress palette 1
        guard let palette1 = decompressPCSPalette(data: data, offset: &offset, expectedWords: 9616) else { return nil }
        
        var screen2: Data? = nil
        var palette2: [UInt16]? = nil
        
        if screenMode != 0 {
            // Alternating screen mode. Read second screen and second palette
            guard let s2 = decompressPCSScreen(data: data, offset: &offset, expectedSize: 32000) else { return nil }
            guard let p2 = decompressPCSPalette(data: data, offset: &offset, expectedWords: 9616) else { return nil }
            
            screen2 = s2
            palette2 = p2
            
            // Apply XOR modifications if flag bits are NOT set
            // bit 0 (0x01) not set: second screen data is xor'ed with first screen
            if (screenMode & 0x01) == 0 {
                var xoredScreen = Data(repeating: 0, count: 32000)
                for idx in 0..<32000 {
                    xoredScreen[idx] = s2[idx] ^ screen1[idx]
                }
                screen2 = xoredScreen
            }
            
            // bit 1 (0x02) not set: second color palette is xor'ed with first
            if (screenMode & 0x02) == 0 {
                var xoredPalette = [UInt16](repeating: 0, count: 9616)
                for idx in 0..<9616 {
                    xoredPalette[idx] = p2[idx] ^ palette1[idx]
                }
                palette2 = xoredPalette
            }
        }
        
        // Map palettes to 32-bit ARGB values
        var palette1ARGB = [UInt32]()
        palette1ARGB.reserveCapacity(9616)
        for w in palette1 {
            palette1ARGB.append(decodeAtariColor(w))
        }
        
        var palette2ARGB: [UInt32]? = nil
        if let p2 = palette2 {
            var p2ARGB = [UInt32]()
            p2ARGB.reserveCapacity(9616)
            for w in p2 {
                p2ARGB.append(decodeAtariColor(w))
            }
            palette2ARGB = p2ARGB
        }
        
        // Render pixels
        var pixels = [UInt32](repeating: 0xFF000000, count: 320 * 200)
        
        for y in 0..<200 {
            let lineOffset = y * 160
            for group in 0..<20 {
                let groupOffset = lineOffset + group * 8
                
                // Screen 1 words
                let w0_1 = screen1.readUInt16BE(at: groupOffset)
                let w1_1 = screen1.readUInt16BE(at: groupOffset + 2)
                let w2_1 = screen1.readUInt16BE(at: groupOffset + 4)
                let w3_1 = screen1.readUInt16BE(at: groupOffset + 6)
                
                // Screen 2 words (if alternating mode)
                let w0_2 = screen2?.readUInt16BE(at: groupOffset) ?? 0
                let w1_2 = screen2?.readUInt16BE(at: groupOffset + 2) ?? 0
                let w2_2 = screen2?.readUInt16BE(at: groupOffset + 4) ?? 0
                let w3_2 = screen2?.readUInt16BE(at: groupOffset + 6) ?? 0
                
                for p in 0..<16 {
                    let shift = 15 - p
                    
                    // Screen 1 pixel value
                    let b0_1 = Int((w0_1 >> shift) & 1)
                    let b1_1 = Int((w1_1 >> shift) & 1)
                    let b2_1 = Int((w2_1 >> shift) & 1)
                    let b3_1 = Int((w3_1 >> shift) & 1)
                    let c1 = (b3_1 << 3) | (b2_1 << 2) | (b1_1 << 1) | b0_1
                    
                    let screenX = group * 16 + p
                    let paletteIdx1 = findPCSIndex(x: screenX, c: c1)
                    let lookupIdx1 = y * 48 + paletteIdx1
                    let color1 = lookupIdx1 < palette1ARGB.count ? palette1ARGB[lookupIdx1] : 0xFF000000
                    
                    var finalColor = color1
                    
                    if let _ = screen2, let p2ARGB = palette2ARGB {
                        // Screen 2 pixel value
                        let b0_2 = Int((w0_2 >> shift) & 1)
                        let b1_2 = Int((w1_2 >> shift) & 1)
                        let b2_2 = Int((w2_2 >> shift) & 1)
                        let b3_2 = Int((w3_2 >> shift) & 1)
                        let c2 = (b3_2 << 3) | (b2_2 << 2) | (b1_2 << 1) | b0_2
                        
                        let paletteIdx2 = findPCSIndex(x: screenX, c: c2)
                        let lookupIdx2 = y * 48 + paletteIdx2
                        let color2 = lookupIdx2 < p2ARGB.count ? p2ARGB[lookupIdx2] : 0xFF000000
                        
                        // Blend color1 and color2
                        let r1 = (color1 >> 16) & 0xFF
                        let g1 = (color1 >> 8) & 0xFF
                        let b1 = color1 & 0xFF
                        
                        let r2 = (color2 >> 16) & 0xFF
                        let g2 = (color2 >> 8) & 0xFF
                        let b2 = color2 & 0xFF
                        
                        let r = (r1 + r2) / 2
                        let g = (g1 + g2) / 2
                        let b = (b1 + b2) / 2
                        
                        finalColor = (0xFF << 24) | (r << 16) | (g << 8) | b
                    }
                    
                    pixels[y * 320 + screenX] = finalColor
                }
            }
        }
        
        guard let cgImg = makeCGImage(width: 320, height: 200, pixels: pixels) else { return nil }
        
        // Grab preview palette from the middle scanline of screen 1 (first 16 colors)
        var previewPalette = [UInt32]()
        let midScanlineOffset = 100 * 48
        if midScanlineOffset + 16 <= palette1ARGB.count {
            previewPalette = Array(palette1ARGB[midScanlineOffset..<midScanlineOffset+16])
        }
        
        let formatText = screenMode == 0 ? "PhotoChrome Screen (Single)" : "PhotoChrome Screen (Alternating)"
        
        return DecodedAtariSTImage(
            cgImage: cgImg,
            formatName: formatText,
            resolutionText: "320x200 (PhotoChrome mode)",
            palette: previewPalette.isEmpty ? Array(repeating: 0xFF000000, count: 16) : previewPalette
        )
    }

    private static func findPCSIndex(x: Int, c: Int) -> Int {
        var x1 = 4 * c
        var index = c
        if x >= x1 {
            index += 16
        }
        if (x >= (x1 + 64 + 12)) && (c < 14) {
            index += 16
        }
        if (x >= (132 + 16)) && (c == 14) {
            index += 16
        }
        if (x >= (132 + 20)) && (c == 15) {
            index += 16
        }
        x1 = 10 * c
        if (c & 1) == 1 {
            x1 -= 6
        }
        if (x >= (176 + x1)) && (c < 14) {
            index += 16
        }
        return index
    }

    private static func decompressPCSScreen(data: Data, offset: inout Int, expectedSize: Int) -> Data? {
        guard offset + 2 <= data.count else { return nil }
        let ctrlBytesCount = Int(data.readUInt16BE(at: offset))
        offset += 2
        
        guard offset + ctrlBytesCount <= data.count else { return nil }
        
        var output = Data()
        output.reserveCapacity(expectedSize)
        
        var c = offset
        var d = offset + ctrlBytesCount
        
        offset += ctrlBytesCount
        
        while output.count < expectedSize {
            guard c < offset else { break }
            let x = Int8(bitPattern: data[c])
            c += 1
            
            if x < 0 {
                let count = -Int(x)
                guard d + count <= data.count else { return nil }
                output.append(data[d ..< d + count])
                d += count
            } else if x == 0 {
                guard c + 2 <= offset else { return nil }
                let count = Int(data.readUInt16BE(at: c))
                c += 2
                
                guard d < data.count else { return nil }
                let val = data[d]
                d += 1
                
                let repeatCount = min(count, expectedSize - output.count)
                output.append(contentsOf: repeatElement(val, count: repeatCount))
            } else if x == 1 {
                guard c + 2 <= offset else { return nil }
                let count = Int(data.readUInt16BE(at: c))
                c += 2
                
                guard d + count <= data.count else { return nil }
                output.append(data[d ..< d + count])
                d += count
            } else { // x > 1
                let count = Int(x)
                guard d < data.count else { return nil }
                let val = data[d]
                d += 1
                
                let repeatCount = min(count, expectedSize - output.count)
                output.append(contentsOf: repeatElement(val, count: repeatCount))
            }
        }
        
        offset = d
        return output
    }

    private static func decompressPCSPalette(data: Data, offset: inout Int, expectedWords: Int) -> [UInt16]? {
        guard offset + 2 <= data.count else { return nil }
        let ctrlBytesCount = Int(data.readUInt16BE(at: offset))
        offset += 2
        
        guard offset + ctrlBytesCount <= data.count else { return nil }
        
        var output = [UInt16]()
        output.reserveCapacity(expectedWords)
        
        var c = offset
        var d = offset + ctrlBytesCount
        
        offset += ctrlBytesCount
        
        while output.count < expectedWords {
            guard c < offset else { break }
            let x = Int8(bitPattern: data[c])
            c += 1
            
            if x < 0 {
                let count = -Int(x)
                guard d + count * 2 <= data.count else { return nil }
                for _ in 0..<count {
                    output.append(data.readUInt16BE(at: d))
                    d += 2
                }
            } else if x == 0 {
                guard c + 2 <= offset else { return nil }
                let count = Int(data.readUInt16BE(at: c))
                c += 2
                
                guard d + 2 <= data.count else { return nil }
                let val = data.readUInt16BE(at: d)
                d += 2
                
                let repeatCount = min(count, expectedWords - output.count)
                output.append(contentsOf: repeatElement(val, count: repeatCount))
            } else if x == 1 {
                guard c + 2 <= offset else { return nil }
                let count = Int(data.readUInt16BE(at: c))
                c += 2
                
                guard d + count * 2 <= data.count else { return nil }
                for _ in 0..<count {
                    output.append(data.readUInt16BE(at: d))
                    d += 2
                }
            } else { // x > 1
                let count = Int(x)
                guard d + 2 <= data.count else { return nil }
                let val = data.readUInt16BE(at: d)
                d += 2
                
                let repeatCount = min(count, expectedWords - output.count)
                output.append(contentsOf: repeatElement(val, count: repeatCount))
            }
        }
        
        offset = d
        return output
    }

    // MARK: - Planar Screen Decoder

    private static func decodePlanarScreen(data: Data, resolution: Int, palette: [UInt32]) -> CGImage? {
        switch resolution {
        case 0:
            var pixels = [UInt32](repeating: 0xFF000000, count: 320 * 200)
            for y in 0..<200 {
                let lineOffset = y * 160
                for group in 0..<20 {
                    let groupOffset = lineOffset + group * 8
                    let w0 = data.readUInt16BE(at: groupOffset)
                    let w1 = data.readUInt16BE(at: groupOffset + 2)
                    let w2 = data.readUInt16BE(at: groupOffset + 4)
                    let w3 = data.readUInt16BE(at: groupOffset + 6)
                    
                    for p in 0..<16 {
                        let shift = 15 - p
                        let b0 = Int((w0 >> shift) & 1)
                        let b1 = Int((w1 >> shift) & 1)
                        let b2 = Int((w2 >> shift) & 1)
                        let b3 = Int((w3 >> shift) & 1)
                        let c = (b3 << 3) | (b2 << 2) | (b1 << 1) | b0
                        
                        let color = (c < palette.count) ? palette[c] : 0xFF000000
                        pixels[y * 320 + group * 16 + p] = color
                    }
                }
            }
            return makeCGImage(width: 320, height: 200, pixels: pixels)
            
        case 1:
            var pixels = [UInt32](repeating: 0xFF000000, count: 640 * 200)
            for y in 0..<200 {
                let lineOffset = y * 160
                for group in 0..<40 {
                    let groupOffset = lineOffset + group * 4
                    let w0 = data.readUInt16BE(at: groupOffset)
                    let w1 = data.readUInt16BE(at: groupOffset + 2)
                    
                    for p in 0..<16 {
                        let shift = 15 - p
                        let b0 = Int((w0 >> shift) & 1)
                        let b1 = Int((w1 >> shift) & 1)
                        let c = (b1 << 1) | b0
                        
                        let color = (c < palette.count) ? palette[c] : 0xFF000000
                        pixels[y * 640 + group * 16 + p] = color
                    }
                }
            }
            return makeCGImage(width: 640, height: 200, pixels: pixels)
            
        case 2:
            var pixels = [UInt32](repeating: 0xFFFFFFFF, count: 640 * 400)
            for y in 0..<400 {
                let lineOffset = y * 80
                for group in 0..<40 {
                    let groupOffset = lineOffset + group * 2
                    let w0 = data.readUInt16BE(at: groupOffset)
                    
                    for p in 0..<16 {
                        let bit = (w0 >> (15 - p)) & 1
                        let color: UInt32 = (bit == 0) ? 0xFFFFFFFF : 0xFF000000
                        pixels[y * 640 + group * 16 + p] = color
                    }
                }
            }
            return makeCGImage(width: 640, height: 400, pixels: pixels)
            
        default:
            return nil
        }
    }

    // MARK: - CGImage Factory

    private static func makeCGImage(width: Int, height: Int, pixels: [UInt32]) -> CGImage? {
        let dataCount = pixels.count * MemoryLayout<UInt32>.size
        let pointer = UnsafeMutablePointer<UInt32>.allocate(capacity: pixels.count)
        pointer.initialize(from: pixels, count: pixels.count)
        
        guard let provider = CGDataProvider(dataInfo: nil, data: pointer, size: dataCount, releaseData: { _, data, _ in
            UnsafeMutableRawPointer(mutating: data).deallocate()
        }) else {
            pointer.deallocate()
            return nil
        }
        
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        
        return CGImage(
            width: width,
            height: height,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: bitmapInfo,
            provider: provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
        )
    }
}
