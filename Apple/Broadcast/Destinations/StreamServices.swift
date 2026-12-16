import Foundation

/// A place a church can stream to: what it is called, where its picture goes and where its stream key is found.
/// Every service works with a stream key. One with `signIn` can also do the rest itself once a person signs in.
struct StreamService: Identifiable, Equatable {
    enum Group: String, CaseIterable {
        case popular, church, everywhere, hosts, more
        var title: String {
            switch self {
            case .popular: "Popular"
            case .church: "Churches and events"
            case .everywhere: "Send to many places at once"
            case .hosts: "Video hosting"
            case .more: "More services"
            }
        }
    }

    /// The services Screens can sign in to.
    enum SignIn: String { case youTube = "youtube", twitch }

    var id: String
    var name: String
    var group: Group
    /// Where the picture is sent. Empty when the service gives each person an address of their own.
    var server = ""
    /// The page that shows a person their stream key.
    var keyPage = ""
    /// The most video the service takes, in kilobits a second. Screens sends it no more than this.
    var maxKbps: Int?
    /// The service gives a new key for every stream, so Screens asks for it before each one.
    var newKeyEachTime = false
    var signIn: SignIn?
    /// The tile's color, and its symbol or letters.
    var tint = "5C6470"
    var symbol: String?
    /// Something a person should know before choosing it.
    var note = ""

    var keyURL: URL? { URL(string: keyPage).flatMap { $0.scheme == "https" ? $0 : nil } }
    /// Letters for a service without a symbol.
    var initials: String {
        let words = name.split(whereSeparator: { " .&".contains($0) }).filter { $0.first?.isLetter == true }
        return words.count > 1 && name.count > 8 ? words.prefix(2).compactMap { $0.first.map(String.init) }.joined() : String(name.prefix(1))
    }

    static let customID = "custom"

    static func named(_ id: String) -> StreamService { all.first { $0.id == id } ?? all.first { $0.id == customID }! }

    static func search(_ words: String) -> [StreamService] {
        let words = words.trimmingCharacters(in: .whitespaces)
        return words.isEmpty ? all : all.filter { $0.name.localizedCaseInsensitiveContains(words) || $0.id.contains(words.lowercased()) }
    }

    /// Each address is the service's closest or main one. A person whose dashboard shows another can type that instead.
    static let all: [StreamService] = [
        .init(id: "youtube", name: "YouTube", group: .popular, server: "rtmps://a.rtmps.youtube.com:443/live2", keyPage: "https://studio.youtube.com/", signIn: .youTube, tint: "E53935", symbol: "play.fill"),
        .init(id: "facebook", name: "Facebook", group: .popular, server: "rtmps://live-api-s.facebook.com:443/rtmp/", keyPage: "https://www.facebook.com/live/producer", maxKbps: 9000, tint: "1877F2", symbol: "person.2.fill",
              note: "In Live Producer, choose Streaming software and turn on Persistent stream key so you only copy it once."),
        .init(id: "instagram", name: "Instagram", group: .popular, server: "rtmps://live-upload.instagram.com:443/rtmp/", keyPage: "https://www.instagram.com/", maxKbps: 6000, newKeyEachTime: true, tint: "C13584", symbol: "camera.fill",
              note: "Instagram gives a new key for each stream and shows streams upright, so a wide picture has space above and below it."),
        .init(id: "twitch", name: "Twitch", group: .popular, server: "rtmps://ingest.global-contribute.live-video.net/app", keyPage: "https://dashboard.twitch.tv/settings/stream", maxKbps: 6000, signIn: .twitch, tint: "9146FF", symbol: "gamecontroller.fill"),
        .init(id: "x", name: "X", group: .popular, server: "rtmp://va.pscp.tv:80/x", keyPage: "https://studio.x.com/producer/sources", maxKbps: 12000, tint: "3A3D42"),
        .init(id: "linkedin", name: "LinkedIn", group: .popular, keyPage: "https://www.linkedin.com/video/golive/now", maxKbps: 6000, newKeyEachTime: true, tint: "0A66C2", symbol: "briefcase.fill",
              note: "LinkedIn gives a new address and key for each event."),
        .init(id: "tiktok", name: "TikTok", group: .popular, keyPage: "https://livecenter.tiktok.com/producer", maxKbps: 6000, newKeyEachTime: true, tint: "1E9E9A", symbol: "music.note",
              note: "TikTok gives a new address and key for each stream, to accounts it lets stream from a computer."),
        .init(id: "vimeo", name: "Vimeo", group: .popular, server: "rtmps://rtmp-global.cloud.vimeo.com:443/live", keyPage: "https://vimeo.com/manage/videos", tint: "17A6D8", symbol: "video.fill"),
        .init(id: "kick", name: "Kick", group: .popular, keyPage: "https://dashboard.kick.com/", maxKbps: 8000, tint: "2E9E2B"),
        .init(id: "rumble", name: "Rumble", group: .popular, keyPage: "https://rumble.com/account/livestream-api", tint: "5FA32D"),
        .init(id: "amazon_live", name: "Amazon Live", group: .popular, keyPage: "https://www.amazon.com/live/creator", tint: "D98207", symbol: "cart.fill"),
        .init(id: customID, name: "Other service", group: .popular, tint: "5C6470", symbol: "antenna.radiowaves.left.and.right", note: "Any service that gives you an RTMP address and a stream key."),

        .init(id: "boxcast", name: "BoxCast", group: .church, server: "rtmp://rtmp.boxcast.com/live", keyPage: "https://dashboard.boxcast.com/#/sources", tint: "2F6DB5", symbol: "shippingbox.fill"),
        .init(id: "sermonaudio", name: "SermonAudio", group: .church, server: "rtmp://webcast.sermonaudio.com/sa", maxKbps: 2000, tint: "3C6E9F", symbol: "book.closed.fill"),
        .init(id: "lightcast", name: "Lightcast", group: .church, server: "rtmp://ingest-na1.live.lightcast.com/in", maxKbps: 6000, tint: "D0702C", symbol: "sun.max.fill"),
        .init(id: "dacast", name: "Dacast", group: .church, maxKbps: 7000, tint: "2B8FC9"),
        .init(id: "disciple", name: "Disciple", group: .church, server: "rtmp://rtmp.disciplemedia.com/b-fme", tint: "6A55C9", symbol: "person.3.fill"),
        .init(id: "uscreen", name: "Uscreen", group: .church, server: "rtmp://global-live.uscreen.app:5222/app", maxKbps: 8000, tint: "3A63E0"),
        .init(id: "eventlive", name: "EventLive", group: .church, server: "rtmp://go.eventlive.pro/live", maxKbps: 3000, tint: "B54A7A", symbol: "calendar"),
        .init(id: "eventials", name: "Eventials", group: .church, server: "rtmp://transmission.eventials.com/eventialsLiveOrigin", maxKbps: 900, tint: "2E8B73"),
        .init(id: "enchant", name: "Enchant Events", group: .church, server: "rtmps://stream.enchant.cloud:443/live", maxKbps: 9000, tint: "8A4FC7", symbol: "wand.and.stars"),
        .init(id: "sympla", name: "Sympla", group: .church, server: "rtmp://rtmp.sympla.com.br:5222/app", maxKbps: 5000, tint: "2A7DE1"),
        .init(id: "phonelive", name: "PhoneLiveStreaming", group: .church, server: "rtmp://live.phonelivestreaming.com/live/", keyPage: "https://app.phonelivestreaming.com/media/rtmp", maxKbps: 128, tint: "3F8F5B", symbol: "phone.fill",
              note: "People listen by calling a phone number, so it takes almost no picture."),
        .init(id: "nfhs", name: "NFHS Network", group: .church, server: "rtmp://video.nfhsnetwork.com/manual", keyPage: "https://console.nfhsnetwork.com/nfhs-events/", tint: "24508F", symbol: "sportscourt.fill"),
        .init(id: "homeground", name: "Homeground", group: .church, server: "rtmp://stream.homegroundapp.com/live", maxKbps: 3500, tint: "40804B"),
        .init(id: "meridix", name: "Meridix", group: .church, server: "rtmp://publish.meridix.com/live", maxKbps: 3500, tint: "54708C"),
        .init(id: "mixcloud", name: "Mixcloud", group: .church, server: "rtmp://rtmp.mixcloud.com/broadcast", maxKbps: 6000, tint: "5000C9", symbol: "waveform"),

        .init(id: "restream", name: "Restream", group: .everywhere, server: "rtmp://live.restream.io/live", keyPage: "https://app.restream.io/channel", tint: "2C6BE5", symbol: "arrow.triangle.branch"),
        .init(id: "switchboard", name: "Switchboard Live", group: .everywhere, server: "rtmps://live.sb.zone:443/live", tint: "E06A2C", symbol: "switch.2"),
        .init(id: "onestream", name: "OneStream Live", group: .everywhere, keyPage: "https://app.onestream.live/", tint: "2D7FF0", symbol: "1.circle.fill"),
        .init(id: "castr", name: "Castr", group: .everywhere, server: "rtmp://cg.castr.io/static", tint: "3554D1"),
        .init(id: "livepush", name: "Livepush", group: .everywhere, server: "rtmp://dc-global.livepush.io/live", maxKbps: 16000, tint: "7A3FD0"),
        .init(id: "polystreamer", name: "PolyStreamer", group: .everywhere, server: "rtmp://live.polystreamer.com/live", tint: "2B9AA0"),
        .init(id: "streamway", name: "Streamway", group: .everywhere, server: "rtmp://injest.streamway.in/LiveApp", keyPage: "https://app.streamway.in/broadcasts", tint: "446FC2"),
        .init(id: "konduit", name: "Konduit", group: .everywhere, server: "rtmp://rtmp.konduit.live/live", tint: "57606F"),
        .init(id: "irltoolkit", name: "IRLToolkit", group: .everywhere, server: "rtmps://stream.global.irl.run/ingest", keyPage: "https://irl.run/settings/ingest/", maxKbps: 20000, tint: "B8562F"),
        .init(id: "masterstream", name: "MasterStream", group: .everywhere, server: "rtmp://live1.masterstream.ir/live", keyPage: "https://masterstream.ir/control-panel/streaming", maxKbps: 6000, tint: "347C6D"),

        .init(id: "amazon_ivs", name: "Amazon IVS", group: .hosts, tint: "D98207", symbol: "server.rack", note: "Each channel has its own address. Copy it with its key from the AWS console."),
        .init(id: "mux", name: "Mux", group: .hosts, server: "rtmps://global-live.mux.com:443/app", keyPage: "https://dashboard.mux.com/", maxKbps: 5000, tint: "D6336C"),
        .init(id: "api_video", name: "api.video", group: .hosts, server: "rtmp://broadcast.api.video/s", keyPage: "https://dashboard.api.video/", maxKbps: 20000, tint: "DB6B2B"),
        .init(id: "bitmovin", name: "Bitmovin", group: .hosts, server: "rtmp://live-input.bitmovin.com/streams", keyPage: "https://bitmovin.com/dashboard/streams", tint: "2A7FC1"),
        .init(id: "livepeer", name: "Livepeer Studio", group: .hosts, server: "rtmp://rtmp.livepeer.com/live", keyPage: "https://livepeer.studio/dashboard/streams", maxKbps: 20000, tint: "1F8F63"),
        .init(id: "dolby", name: "Dolby OptiView", group: .hosts, server: "rtmps://rtmp-auto.millicast.com:443/v2/pub", keyPage: "https://streaming.dolby.io", tint: "505866"),
        .init(id: "nanostream", name: "nanoStream", group: .hosts, server: "rtmps://bintu-stream.nanocosmos.de:1937/live", keyPage: "https://bintu-cloud-frontend.nanocosmos.de/organisation", maxKbps: 5000, tint: "2E79A8"),
        .init(id: "vindral", name: "Vindral", group: .hosts, server: "rtmps://rtmp.global.cdn.vindral.com/publish", keyPage: "https://portal.cdn.vindral.com/channels", maxKbps: 20000, tint: "6754B8"),
        .init(id: "wpstream", name: "WpStream", group: .hosts, server: "rtmp://ingest.wpstream.net/golive", keyPage: "https://wpstream.net/", tint: "2F74A3"),
        .init(id: "viloud", name: "Viloud", group: .hosts, server: "rtmp://live.viloud.tv:5222/app", maxKbps: 5000, tint: "8353B3"),
        .init(id: "boomstream", name: "Boomstream", group: .hosts, server: "rtmp://live.boomstream.com/live", tint: "C24A3A"),
        .init(id: "web_tv", name: "Web.TV", group: .hosts, server: "rtmp://live3.origins.web.tv/liveext", maxKbps: 3500, tint: "4E7396"),
        .init(id: "sheeta", name: "sheeta", group: .hosts, server: "rtmp://lsm.sheeta.com:1935/lsm", maxKbps: 9000, tint: "567A4A"),
        .init(id: "vault", name: "Vault", group: .hosts, server: "rtmp://ingest-us-west.vault.root-space.eu/app", keyPage: "https://vault.root-space.eu/recordings", maxKbps: 7800, tint: "606877"),

        .init(id: "trovo", name: "Trovo", group: .more, server: "rtmp://livepush.trovo.live/live/", keyPage: "https://studio.trovo.live/mychannel/stream", maxKbps: 9000, tint: "1D9A6C"),
        .init(id: "dlive", name: "DLive", group: .more, server: "rtmp://stream.dlive.tv/live", maxKbps: 6000, tint: "B8901C"),
        .init(id: "steam", name: "Steam", group: .more, server: "rtmp://ingest-rtmp.broadcast.steamcontent.com/app", maxKbps: 7000, tint: "2C4A6B"),
        .init(id: "soop", name: "SOOP", group: .more, server: "rtmp://global-stream.sooplive.com/app", keyPage: "https://www.sooplive.com/dashboard", maxKbps: 8000, tint: "2878C8"),
        .init(id: "soop_korea", name: "SOOP Korea", group: .more, server: "rtmp://stream.sooplive.co.kr/app/", maxKbps: 8000, tint: "2878C8"),
        .init(id: "chzzk", name: "CHZZK", group: .more, server: "rtmp://global-rtmp.lip2.navercorp.com:8080/relay", keyPage: "https://studio.chzzk.naver.com/setting", maxKbps: 8000, tint: "1C9C6B"),
        .init(id: "bilibili", name: "Bilibili", group: .more, server: "rtmp://live-push.bilivideo.com/live-bvc/", keyPage: "https://link.bilibili.com/p/center/index#/my-room/start-live", tint: "2493BE"),
        .init(id: "kuaishou", name: "Kuaishou", group: .more, server: "rtmp://open-push.voip.yximgs.com/gifshow/", keyPage: "https://studio.kuaishou.com/live/list", tint: "D8652A"),
        .init(id: "niconico", name: "niconico", group: .more, server: "rtmp://liveorigin.dlive.nicovideo.jp/live/input", maxKbps: 5808, tint: "50565F"),
        .init(id: "openrec", name: "OPENREC.tv", group: .more, server: "rtmp://a.station.openrec.tv:1935/live1", keyPage: "https://www.openrec.tv/dashboard/live", maxKbps: 5000, tint: "C9672C"),
        .init(id: "whowatch", name: "Whowatch", group: .more, server: "rtmp://live.whowatch.tv/live/", keyPage: "https://whowatch.tv/publish", maxKbps: 1800, tint: "C75A88"),
        .init(id: "showroom", name: "SHOWROOM", group: .more, maxKbps: 1500, tint: "9A4C9E"),
        .init(id: "kakaotv", name: "KakaoTV", group: .more, server: "rtmp://rtmp.play.kakao.com/kakaotv", maxKbps: 8000, tint: "A98A16"),
        .init(id: "mylive", name: "MyLive", group: .more, server: "rtmp://stream.mylive.in.th/live", maxKbps: 7000, tint: "B4487B"),
        .init(id: "nimo", name: "Nimo TV", group: .more, server: "rtmp://txpush.rtmp.nimo.tv/live/", maxKbps: 6000, tint: "3B8DB8"),
        .init(id: "jio", name: "JioGames", group: .more, server: "rtmp://livepub1.api.engageapps.jio/live", tint: "2A4FB0"),
        .init(id: "aparat", name: "Aparat", group: .more, server: "rtmp://rtmp.cdn.asset.aparat.com:443/event", maxKbps: 6000, tint: "C23B5E"),
        .init(id: "lahzenegar", name: "Lahzenegar", group: .more, server: "rtmp://rtmp.lahzecdn.com/pro", maxKbps: 4000, tint: "3F7F9E"),
        .init(id: "goodgame", name: "GoodGame", group: .more, server: "rtmp://msk.goodgame.ru:1940/live", tint: "3C76A6"),
        .init(id: "picarto", name: "Picarto", group: .more, server: "rtmp://live.us.picarto.tv/golive", maxKbps: 3500, tint: "2E9B62"),
        .init(id: "piczel", name: "Piczel.tv", group: .more, server: "rtmp://boston.piczel.tv/live", maxKbps: 2500, tint: "5A6EA8"),
        .init(id: "eplay", name: "ePlay", group: .more, server: "rtmp://live.eplay.link/origin", maxKbps: 7500, tint: "3A6FB8"),
        .init(id: "loola", name: "Loola.tv", group: .more, server: "rtmp://rtmp.loola.tv/push", maxKbps: 2500, tint: "B5553F"),
        .init(id: "lovecast", name: "Lovecast", group: .more, server: "rtmp://live-a.lovecastapp.com:5222/app", maxKbps: 8000, tint: "C2476C"),
        .init(id: "luzento", name: "Luzento", group: .more, server: "rtmp://ingest.luzento.com/live", keyPage: "https://cms.luzento.com/dashboard/stream-key", maxKbps: 6000, tint: "4A7B8C"),
        .init(id: "shareplay", name: "SharePlay.tv", group: .more, server: "rtmp://stream.shareplay.tv", keyPage: "https://playstudio.shareplay.tv/stream/settings", maxKbps: 12000, tint: "5560C0"),
        .init(id: "angelthump", name: "AngelThump", group: .more, server: "rtmp://ingest.angelthump.com/live", maxKbps: 3500, tint: "6C7685"),
        .init(id: "vaughn", name: "Vaughn Live", group: .more, server: "rtmp://live-iad.vaughnsoft.net/live", maxKbps: 15000, tint: "3E6B99"),
        .init(id: "breakers", name: "Breakers.TV", group: .more, server: "rtmp://live-iad.vaughnsoft.net/live", maxKbps: 15000, tint: "4C7F6A"),
        .init(id: "vrcdn", name: "VRCDN", group: .more, server: "rtmp://ingest.vrcdn.live/live", maxKbps: 6000, tint: "3B6EA0")
    ]
}
