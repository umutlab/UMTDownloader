import Foundation
import VideoToolbox

struct Clip: Codable, Hashable {
    var start = 0
    var end = 0
}

/// Property names double as the JSON keys that Engine/umt_engine.py reads.
struct Preferences: Codable, Equatable {
    // Format
    var audioOnly = false
    var videoFormat = "compatible"
    var resolution = "best"
    var customAudioPreset = false
    var audioFormat = ""
    var audioQuality = ""
    var convertAudio = ""
    var formatSorting = false
    var sortingFields = ""
    var mergeMkv = false

    // Subtitles
    var subtitles = false
    var embedSubtitles = false
    var keepSubtitles = false
    var autoSubtitles = false
    var translatedSubtitles = false
    var subtitleLanguages = "en.*,.*-orig"
    var subtitleFormat = ""

    // Extras
    var embedThumbnail = false
    var saveThumbnail = false
    var embedMetadata = true
    var cropArtwork = false
    var sponsorBlock = ""

    // Files
    var restrictFilenames = false
    var extractorSubdirectory = false
    var playlistSubdirectory = false
    var outputTemplate = Self.defaultTemplate
    var useArchive = false
    var saveToPhotos = false
    var privateMode = false

    // Network
    var cellular = false
    var concurrentFragments = 8
    var rateLimit = 0
    var proxy = ""
    var forceIpv4 = false
    var useCookies = false

    // Chosen for a single download
    var formatId = ""
    var mergeAudioStreams = false
    var clips: [Clip] = []
    var newTitle = ""
    var splitChapters = false

    // Filled in when a job starts
    var av1Hardware = false
    var cookiesFile = ""
    var userAgent = ""
    var archiveFile = ""

    static let defaultTemplate = "%(title).200B [%(id)s].%(ext)s"
    static let supportsAV1 = VTIsHardwareDecodeSupported(kCMVideoCodecType_AV1)
}

extension Preferences {
    /// Keeps defaults for keys that data saved by another version lacks.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        var value = Preferences()
        func read<T: Decodable>(_ key: CodingKeys, _ path: WritableKeyPath<Preferences, T>) {
            if let stored = try? container.decode(T.self, forKey: key) { value[keyPath: path] = stored }
        }
        read(.audioOnly, \.audioOnly)
        read(.videoFormat, \.videoFormat)
        read(.resolution, \.resolution)
        read(.customAudioPreset, \.customAudioPreset)
        read(.audioFormat, \.audioFormat)
        read(.audioQuality, \.audioQuality)
        read(.convertAudio, \.convertAudio)
        read(.formatSorting, \.formatSorting)
        read(.sortingFields, \.sortingFields)
        read(.mergeMkv, \.mergeMkv)
        read(.subtitles, \.subtitles)
        read(.embedSubtitles, \.embedSubtitles)
        read(.keepSubtitles, \.keepSubtitles)
        read(.autoSubtitles, \.autoSubtitles)
        read(.translatedSubtitles, \.translatedSubtitles)
        read(.subtitleLanguages, \.subtitleLanguages)
        read(.subtitleFormat, \.subtitleFormat)
        read(.embedThumbnail, \.embedThumbnail)
        read(.saveThumbnail, \.saveThumbnail)
        read(.embedMetadata, \.embedMetadata)
        read(.cropArtwork, \.cropArtwork)
        read(.sponsorBlock, \.sponsorBlock)
        read(.restrictFilenames, \.restrictFilenames)
        read(.extractorSubdirectory, \.extractorSubdirectory)
        read(.playlistSubdirectory, \.playlistSubdirectory)
        read(.outputTemplate, \.outputTemplate)
        read(.useArchive, \.useArchive)
        read(.saveToPhotos, \.saveToPhotos)
        read(.privateMode, \.privateMode)
        read(.cellular, \.cellular)
        read(.concurrentFragments, \.concurrentFragments)
        read(.rateLimit, \.rateLimit)
        read(.proxy, \.proxy)
        read(.forceIpv4, \.forceIpv4)
        read(.useCookies, \.useCookies)
        read(.formatId, \.formatId)
        read(.mergeAudioStreams, \.mergeAudioStreams)
        read(.clips, \.clips)
        read(.newTitle, \.newTitle)
        read(.splitChapters, \.splitChapters)
        read(.av1Hardware, \.av1Hardware)
        read(.cookiesFile, \.cookiesFile)
        read(.userAgent, \.userAgent)
        read(.archiveFile, \.archiveFile)
        self = value
    }
}
