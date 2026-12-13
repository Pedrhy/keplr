import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import KeplrUI

Item {
    id: root
    objectName: "jellyfinPluginRoot"

    property var pluginApi: null

    property var cfg: ({})
    property bool connected: false
    property string viewMode: "home" // "home" | "library" | "details" | "settings"
    property var viewStack: []
    property bool loading: false
    property string errorMsg: ""
    property string infoMsg: ""

    property string quickConnectCode: ""
    property string quickConnectSecret: ""

    property var libraries: []
    property var continueWatching: []
    property var nextUp: []
    property var latestItems: []
    property var heroItem: null

    property string activeLibraryId: ""
    property string activeLibraryType: ""
    property string activeLibraryTitle: "All Media"
    property string searchQuery: ""
    property string activeFilter: "all"
    property string activeSort: "recent"
    property var libraryItems: []
    property int libraryTotal: 0

    property var detailItem: null
    property var seasons: []
    property string activeSeasonId: ""
    property var seasonEpisodes: []
    property int selectedAudioIdx: -1
    property int selectedSubIdx: -1
    property int selectedBitrateMbps: 0

    property bool themePlaying: false
    property string activeThemeUrl: ""

    onPluginApiChanged: {
        if (pluginApi) onPluginActivated()
    }

    function onPluginActivated() {
        reloadConfig()
        if (connected && libraries.length === 0) {
            loadHome()
        }
    }

    function onBackRequested() {
        stopTheme()
        if (viewStack.length > 0 || viewMode !== "home") {
            navigateBack()
            return true
        }
        return false
    }

    function reloadConfig() {
        if (!pluginApi) return
        cfg = pluginApi.getConfig() || ({})
        selectedBitrateMbps = Number(cfg.preferredBitrateMbps ?? 0)
        if (serverUrlField.text.trim() === "" && cfg.serverUrl) serverUrlField.text = cfg.serverUrl
        if (usernameField.text.trim() === "" && cfg.username) usernameField.text = cfg.username
        connected = Boolean(cfg.serverUrl && cfg.userId && cfg.accessToken)
    }

    function normUrl(raw) {
        var s = String(raw || "").trim().replace(/\/+$/, "")
        if (s !== "" && s.indexOf("http://") !== 0 && s.indexOf("https://") !== 0) {
            s = "http://" + s
        }
        return s
    }

    function authHeaders(tok) {
        var dev = String(cfg.deviceId || "keplr-desktop-jf").replace(/"/g, "")
        var auth = 'MediaBrowser Client="Keplr", Device="Keplr Desktop", DeviceId="' + dev + '", Version="1.1.0"'
        if (tok && tok.length > 0) auth += ', Token="' + String(tok).replace(/"/g, "") + '"'
        var hdrs = { "Authorization": auth, "X-Emby-Authorization": auth }
        if (tok && tok.length > 0) hdrs["X-Emby-Token"] = tok
        return hdrs
    }

    function jfGet(path, cb) {
        var srv = normUrl(cfg.serverUrl)
        pluginApi.httpRequest({
            method: "GET",
            url: srv + path,
            headers: authHeaders(cfg.accessToken)
        }, cb)
    }

    function jfPost(path, body, tokOverride, cb) {
        var srv = normUrl(serverUrlField.text.trim() || cfg.serverUrl)
        var tok = tokOverride !== undefined ? tokOverride : cfg.accessToken
        pluginApi.httpRequest({
            method: "POST",
            url: srv + path,
            headers: authHeaders(tok),
            body: body !== undefined ? body : null
        }, cb)
    }

    function jfReq(method, path, cb) {
        var srv = normUrl(cfg.serverUrl)
        pluginApi.httpRequest({
            method: method,
            url: srv + path,
            headers: authHeaders(cfg.accessToken)
        }, cb)
    }

    function imgUrl(itemId, kind, tag, w) {
        var srv = normUrl(cfg.serverUrl)
        var tok = encodeURIComponent(String(cfg.accessToken || ""))
        var u = srv + "/Items/" + itemId + "/Images/" + kind + "?fillWidth=" + (w || 360) + "&quality=90"
        if (tag) u += "&tag=" + encodeURIComponent(tag)
        if (tok) u += "&api_key=" + tok
        return u
    }

    function fmtCompactDur(sec) {
        var tot = Math.max(0, Math.round(sec || 0))
        var h = Math.floor(tot / 3600)
        var m = Math.floor((tot % 3600) / 60)
        if (h > 0) return h + "h " + (m < 10 ? "0" : "") + m + "m"
        if (m > 0) return m + "m"
        return tot > 0 ? (tot + "s") : ""
    }

    function normalizeItem(it) {
        if (!it) return null
        var id = String(it.Id || "")
        var itemType = String(it.Type || "")
        var runtimeSec = Number(it.RunTimeTicks || 0) / 10000000.0
        var ud = it.UserData || ({})
        var resumeSec = Number(ud.PlaybackPositionTicks || 0) / 10000000.0
        var seriesId = String(it.SeriesId || "")
        var sNum = Number(it.ParentIndexNumber || 0)
        var eNum = Number(it.IndexNumber || 0)
        var epCode = (itemType === "Episode" && (sNum > 0 || eNum > 0))
            ? ("S" + (sNum < 10 ? "0" : "") + sNum + "E" + (eNum < 10 ? "0" : "") + eNum)
            : ""

        var tags = it.ImageTags || ({})
        var posterUrl = ""
        if (tags.Primary) posterUrl = imgUrl(id, "Primary", tags.Primary, 360)
        else if (seriesId && it.SeriesPrimaryImageTag) posterUrl = imgUrl(seriesId, "Primary", it.SeriesPrimaryImageTag, 360)
        else if (id && (itemType === "CollectionFolder" || itemType === "UserView")) posterUrl = imgUrl(id, "Primary", "", 360)

        var backdropUrl = posterUrl
        if (it.BackdropImageTags && it.BackdropImageTags.length > 0) {
            backdropUrl = imgUrl(id, "Backdrop", it.BackdropImageTags[0], 1280)
        } else if (it.ParentBackdropItemId) {
            var pbt = (it.ParentBackdropImageTags && it.ParentBackdropImageTags.length > 0) ? it.ParentBackdropImageTags[0] : ""
            backdropUrl = imgUrl(it.ParentBackdropItemId, "Backdrop", pbt, 1280)
        }

        var subParts = []
        if (itemType === "Episode") {
            if (it.SeriesName) subParts.push(it.SeriesName)
            if (epCode) subParts.push(epCode)
        } else if (it.ProductionYear) {
            subParts.push(String(it.ProductionYear))
        }
        var dStr = fmtCompactDur(runtimeSec)
        if (dStr) subParts.push(dStr)

        var audioStreams = []
        var subtitleStreams = []
        var msId = id
        var videoCodec = ""
        var resLabel = ""
        if (it.MediaSources && it.MediaSources.length > 0) {
            var ms = it.MediaSources[0]
            msId = String(ms.Id || id)
            var streams = ms.MediaStreams || []
            for (var i = 0; i < streams.length; ++i) {
                var s = streams[i]
                if (s.Type === "Video" && !videoCodec) {
                    videoCodec = String(s.Codec || "").toUpperCase()
                    if (s.Width && s.Height) {
                        resLabel = (s.Height >= 2000 ? "4K" : (s.Height >= 1000 ? "1080p" : s.Height + "p")) + " (" + s.Width + "x" + s.Height + ")"
                    }
                } else if (s.Type === "Audio") {
                    audioStreams.push({
                        index: Number(s.Index),
                        codec: String(s.Codec || ""),
                        lang: String(s.Language || ""),
                        label: String(s.DisplayTitle || s.Title || (s.Language ? s.Language + " " + String(s.Codec || "").toUpperCase() : "Audio")),
                        isDefault: Boolean(s.IsDefault)
                    })
                } else if (s.Type === "Subtitle") {
                    subtitleStreams.push({
                        index: Number(s.Index),
                        codec: String(s.Codec || ""),
                        lang: String(s.Language || ""),
                        label: String(s.DisplayTitle || s.Title || (s.Language ? s.Language + " (" + String(s.Codec || "").toUpperCase() + ")" : "Subtitle")),
                        isDefault: Boolean(s.IsDefault),
                        isExternal: Boolean(s.IsExternal)
                    })
                }
            }
        }

        var chapters = []
        if (it.Chapters && it.Chapters.length > 0) {
            for (var c = 0; c < it.Chapters.length; ++c) {
                var ch = it.Chapters[c]
                chapters.push({
                    name: String(ch.Name || ("Chapter " + (c + 1))),
                    startSec: Number(ch.StartPositionTicks || 0) / 10000000.0
                })
            }
        }

        var people = []
        if (it.People && it.People.length > 0) {
            for (var p = 0; p < Math.min(8, it.People.length); ++p) {
                people.push(String(it.People[p].Name || ""))
            }
        }

        return {
            id: id,
            name: String(it.Name || "Untitled"),
            itemType: itemType,
            collectionType: String(it.CollectionType || ""),
            subtitle: subParts.join(" · "),
            seriesName: String(it.SeriesName || ""),
            seriesId: seriesId,
            seasonId: String(it.SeasonId || ""),
            seasonNum: sNum,
            episodeNum: eNum,
            episodeCode: epCode,
            year: Number(it.ProductionYear || 0),
            officialRating: String(it.OfficialRating || ""),
            rating: it.CommunityRating ? Math.round(Number(it.CommunityRating) * 10) / 10 : 0,
            genres: it.Genres || [],
            people: people,
            chapters: chapters,
            overview: String(it.Overview || ""),
            durationSec: runtimeSec,
            resumeSec: resumeSec,
            progressRatio: (runtimeSec > 1 && resumeSec > 0) ? Math.min(1, resumeSec / runtimeSec) : 0,
            played: Boolean(ud.Played),
            isFavorite: Boolean(ud.IsFavorite),
            posterUrl: posterUrl,
            thumbUrl: posterUrl,
            backdropUrl: backdropUrl,
            mediaSourceId: msId,
            videoCodec: videoCodec,
            resolutionLabel: resLabel,
            audioStreams: audioStreams,
            subtitleStreams: subtitleStreams
        }
    }

    function stopTheme() {
        if (themePlaying && pluginApi) {
            pluginApi.stopThemeAudio()
        }
        themePlaying = false
        activeThemeUrl = ""
    }

    function toggleThemeMute() {
        if (!pluginApi) return
        if (themePlaying) {
            pluginApi.stopThemeAudio()
            themePlaying = false
        } else if (activeThemeUrl !== "") {
            pluginApi.playThemeAudio(activeThemeUrl, "", Number(cfg.themeMusicVolume ?? 35))
            themePlaying = true
        }
    }

    function testServer() {
        if (!pluginApi) return
        errorMsg = ""
        infoMsg = ""
        loading = true
        var srv = normUrl(serverUrlField.text)
        serverUrlField.text = srv
        pluginApi.httpRequest({ method: "GET", url: srv + "/System/Info/Public", headers: authHeaders("") }, function(r) {
            loading = false
            if (r.ok && r.json) {
                infoMsg = "Connected to " + (r.json.ServerName || "Jellyfin") + (r.json.Version ? " (v" + r.json.Version + ")" : "")
            } else {
                errorMsg = r.error || "Unable to reach Jellyfin server."
            }
        })
    }

    function loginPassword() {
        if (!pluginApi) return
        errorMsg = ""
        infoMsg = ""
        loading = true
        var srv = normUrl(serverUrlField.text)
        serverUrlField.text = srv
        var hdrs = authHeaders("")
        hdrs["Content-Type"] = "application/json"
        pluginApi.httpRequest({
            method: "POST",
            url: srv + "/Users/AuthenticateByName",
            headers: hdrs,
            body: { Username: usernameField.text.trim(), Pw: passwordField.text }
        }, function(r) {
            loading = false
            if (r.ok && r.json && r.json.AccessToken && r.json.User) {
                passwordField.text = ""
                completeSignIn(srv, r.json)
            } else {
                errorMsg = r.error || "Sign-in failed. Check server URL, username, and password."
            }
        })
    }

    function startQuickConnect() {
        if (!pluginApi) return
        errorMsg = ""
        infoMsg = ""
        loading = true
        var srv = normUrl(serverUrlField.text)
        serverUrlField.text = srv
        pluginApi.httpRequest({ method: "POST", url: srv + "/QuickConnect/Initiate", headers: authHeaders("") }, function(r) {
            loading = false
            if (r.ok && r.json && r.json.Secret) {
                quickConnectCode = String(r.json.Code || "")
                quickConnectSecret = String(r.json.Secret || "")
                qcPollTimer.start()
            } else {
                errorMsg = r.error || "Quick Connect not enabled on this server."
            }
        })
    }

    function completeSignIn(srv, authJson) {
        qcPollTimer.stop()
        quickConnectCode = ""
        quickConnectSecret = ""
        var uid = String(authJson.User.Id || "")
        var uname = String(authJson.User.Name || "")
        var tok = String(authJson.AccessToken || "")
        pluginApi.mergeConfig({
            serverUrl: srv,
            userId: uid,
            username: uname,
            accessToken: tok
        })
        reloadConfig()
        pluginApi.httpRequest({ method: "GET", url: srv + "/System/Info/Public", headers: authHeaders(tok) }, function(ir) {
            if (ir.ok && ir.json && ir.json.ServerName) {
                pluginApi.mergeConfig({ serverName: String(ir.json.ServerName) })
                reloadConfig()
            }
            loadHome()
        })
    }

    function signOut() {
        stopTheme()
        jfPost("/Sessions/Logout", null, cfg.accessToken, function() {})
        pluginApi.mergeConfig({ userId: "", username: "", accessToken: "" })
        libraries = []
        continueWatching = []
        nextUp = []
        latestItems = []
        libraryItems = []
        detailItem = null
        heroItem = null
        viewStack = []
        viewMode = "home"
        reloadConfig()
    }

    function loadHome() {
        if (!connected) return
        stopTheme()
        errorMsg = ""
        loading = true
        viewMode = "home"
        var uid = cfg.userId
        var fields = "Overview,PrimaryImageAspectRatio,RunTimeTicks,UserData,MediaSources"
        var pending = 4
        function doneOne() { if (--pending <= 0) loading = false }

        jfGet("/Users/" + uid + "/Views", function(r) {
            if (r.ok && r.json && r.json.Items) {
                var arr = []
                for (var i = 0; i < r.json.Items.length; ++i) {
                    var n = normalizeItem(r.json.Items[i])
                    if (n.collectionType !== "books" && n.collectionType !== "photos" && n.collectionType !== "playlists") arr.push(n)
                }
                libraries = arr
            }
            doneOne()
        })
        jfGet("/Users/" + uid + "/Items/Resume?Limit=14&Recursive=true&MediaTypes=Video&Fields=" + fields, function(r) {
            if (r.ok && r.json && r.json.Items) {
                continueWatching = r.json.Items.map(normalizeItem)
                if (continueWatching.length > 0 && !heroItem) heroItem = continueWatching[0]
            }
            doneOne()
        })
        jfGet("/Shows/NextUp?UserId=" + uid + "&Limit=14&Fields=" + fields, function(r) {
            if (r.ok && r.json && r.json.Items) nextUp = r.json.Items.map(normalizeItem)
            doneOne()
        })
        jfGet("/Users/" + uid + "/Items/Latest?Limit=18&Fields=" + fields, function(r) {
            if (r.ok && r.json) {
                var list = r.json.Items ? r.json.Items : (r.json.length !== undefined ? r.json : [])
                latestItems = []
                var normArr = []
                for (var i = 0; i < list.length; ++i) normArr.push(normalizeItem(list[i]))
                latestItems = normArr
                if (!heroItem && latestItems.length > 0) heroItem = latestItems[0]
            }
            doneOne()
        })
    }

    function openLibrary(parentId, title, resetFilters, libType) {
        stopTheme()
        activeLibraryId = parentId || ""
        activeLibraryType = libType || ""
        activeLibraryTitle = title || "Browse Jellyfin"
        if (resetFilters) {
            activeFilter = "all"
            searchQuery = ""
            searchInput.text = ""
        }
        viewMode = "library"
        fetchLibraryItems()
    }

    function fetchLibraryItems() {
        if (!connected) return
        errorMsg = ""
        loading = true
        var isTvLib = activeLibraryType === "tvshows"
        var isMovieLib = activeLibraryType === "movies"
        var isBoxLib = activeLibraryType === "boxsets"
        var useRecursive = true
        if (activeLibraryId !== "" && !isTvLib && !isMovieLib && !isBoxLib && searchQuery === "" && activeFilter === "all") {
            // Unclassified/folder libraries show top-level items cleanly rather than flattening nested episodes
            useRecursive = false
        }
        var params = [
            "Recursive=" + (useRecursive ? "true" : "false"),
            "Fields=" + encodeURIComponent("Overview,PrimaryImageAspectRatio,RunTimeTicks,UserData"),
            "Limit=100",
            "ImageTypeLimit=1",
            "EnableImageTypes=Primary,Backdrop"
        ]
        if (activeLibraryId !== "") params.push("ParentId=" + encodeURIComponent(activeLibraryId))
        if (searchQuery !== "") params.push("SearchTerm=" + encodeURIComponent(searchQuery))
        if (activeFilter === "unwatched") params.push("Filters=IsUnplayed")
        else if (activeFilter === "favorites") params.push("Filters=IsFavorite")

        if (activeFilter === "movies") {
            params.push("IncludeItemTypes=Movie")
        } else if (activeFilter === "series") {
            params.push("IncludeItemTypes=Series")
        } else if (activeFilter === "collections") {
            params.push("IncludeItemTypes=BoxSet")
        } else if (searchQuery !== "") {
            params.push("IncludeItemTypes=Movie,Series,Episode,BoxSet")
        } else if (isTvLib) {
            params.push("IncludeItemTypes=Series")
        } else if (isMovieLib) {
            params.push("IncludeItemTypes=Movie")
        } else if (isBoxLib) {
            params.push("IncludeItemTypes=BoxSet")
        } else if (useRecursive) {
            params.push("IncludeItemTypes=Movie,Series,BoxSet")
        }

        if (activeSort === "name") { params.push("SortBy=SortName"); params.push("SortOrder=Ascending") }
        else if (activeSort === "year") { params.push("SortBy=ProductionYear,SortName"); params.push("SortOrder=Descending") }
        else if (activeSort === "rating") { params.push("SortBy=CommunityRating,SortName"); params.push("SortOrder=Descending") }
        else { params.push("SortBy=DateCreated,SortName"); params.push("SortOrder=Descending") }

        jfGet("/Users/" + cfg.userId + "/Items?" + params.join("&"), function(r) {
            loading = false
            if (r.ok && r.json) {
                libraryItems = (r.json.Items || []).map(normalizeItem)
                libraryTotal = Number(r.json.TotalRecordCount ?? libraryItems.length)
            } else {
                errorMsg = r.error || "Failed to load Jellyfin items."
            }
        })
    }

    function openItemDetails(item) {
        if (!item || !item.id) return
        stopTheme()
        viewStack = viewStack.concat([{ mode: viewMode, libId: activeLibraryId, libTitle: activeLibraryTitle, libType: activeLibraryType }])
        errorMsg = ""
        loading = true
        var uid = cfg.userId
        jfGet("/Users/" + uid + "/Items/" + item.id + "?Fields=Overview,MediaSources,UserData,Genres,People,Chapters", function(r) {
            loading = false
            if (!r.ok || !r.json) {
                errorMsg = r.error || "Failed to load item details."
                return
            }
            var norm = normalizeItem(r.json)
            detailItem = norm
            viewMode = "details"
            seasons = []
            seasonEpisodes = []
            selectedAudioIdx = -1
            selectedSubIdx = -1

            // Probe Theme Music (Theme Player plugin / Jellyfin native ThemeMedia)
            if (Boolean(cfg.themeMusicEnabled ?? true) && !Boolean(keplr.playback.hasMedia)) {
                jfGet("/Items/" + norm.id + "/ThemeMedia?UserId=" + uid + "&InheritFromParent=true", function(tr) {
                    if (!tr.ok || !tr.json || !detailItem || detailItem.id !== norm.id) return
                    var songs = (tr.json.ThemeSongsResult && tr.json.ThemeSongsResult.Items) ? tr.json.ThemeSongsResult.Items : []
                    if (songs.length > 0 && songs[0].Id) {
                        var tUrl = normUrl(cfg.serverUrl) + "/Audio/" + songs[0].Id + "/stream?Static=true&api_key=" + encodeURIComponent(String(cfg.accessToken || ""))
                        activeThemeUrl = tUrl
                        themePlaying = true
                        pluginApi.playThemeAudio(tUrl, "", Number(cfg.themeMusicVolume ?? 35))
                    }
                })
            }

            if (norm.itemType === "Series") {
                jfGet("/Shows/" + norm.id + "/Seasons?UserId=" + uid + "&Fields=Overview,UserData", function(sr) {
                    if (sr.ok && sr.json && sr.json.Items) {
                        seasons = sr.json.Items.map(normalizeItem)
                        if (seasons.length > 0) loadSeasonEpisodes(norm.id, seasons[0].id)
                    }
                })
            } else {
                if (norm.itemType === "Episode" && norm.seriesId !== "") {
                    activeSeasonId = norm.seasonId || ""
                    jfGet("/Shows/" + norm.seriesId + "/Episodes?UserId=" + uid + "&Fields=Overview,MediaSources,UserData,ImageTags", function(er) {
                        if (er.ok && er.json && er.json.Items && detailItem && detailItem.id === norm.id) {
                            seasonEpisodes = er.json.Items.map(normalizeItem)
                        }
                    })
                }
                jfGet("/Items/" + norm.id + "/PlaybackInfo?UserId=" + uid, function(pr) {
                    if (pr.ok && pr.json && pr.json.MediaSources && detailItem && detailItem.id === norm.id) {
                        var rawCopy = Object.assign({}, r.json)
                        rawCopy.MediaSources = pr.json.MediaSources
                        var enriched = normalizeItem(rawCopy)
                        detailItem = enriched
                        var aList = enriched.audioStreams || []
                        for (var i = 0; i < aList.length; ++i) {
                            if (aList[i].isDefault) { selectedAudioIdx = Number(aList[i].index); break }
                        }
                        if (selectedAudioIdx < 0 && aList.length > 0) selectedAudioIdx = Number(aList[0].index)
                    }
                })
            }
        })
    }

    function loadSeasonEpisodes(seriesId, seasonId) {
        activeSeasonId = seasonId || ""
        jfGet("/Shows/" + seriesId + "/Episodes?UserId=" + cfg.userId + "&SeasonId=" + encodeURIComponent(activeSeasonId) + "&Fields=Overview,MediaSources,UserData,ImageTags", function(r) {
            if (r.ok && r.json && r.json.Items) {
                seasonEpisodes = r.json.Items.map(normalizeItem)
            }
        })
    }

    function navigateBack() {
        stopTheme()
        if (viewStack.length > 0) {
            var prev = viewStack[viewStack.length - 1]
            viewStack = viewStack.slice(0, viewStack.length - 1)
            if (prev.mode === "library") {
                activeLibraryId = prev.libId || ""
                activeLibraryType = prev.libType || ""
                activeLibraryTitle = prev.libTitle || "Library"
                viewMode = "library"
            } else {
                viewMode = "home"
            }
        } else if (viewMode !== "home") {
            viewMode = "home"
        } else {
            pluginApi.closeWorkspace()
        }
    }

    function toggleFavorite(item) {
        if (!item || !item.id) return
        var method = Boolean(item.isFavorite) ? "DELETE" : "POST"
        jfReq(method, "/Users/" + cfg.userId + "/FavoriteItems/" + item.id, function(r) {
            if (r.ok && detailItem && detailItem.id === item.id) {
                var c = Object.assign({}, detailItem)
                c.isFavorite = !Boolean(item.isFavorite)
                detailItem = c
            }
        })
    }

    function togglePlayed(item) {
        if (!item || !item.id) return
        var method = Boolean(item.played) ? "DELETE" : "POST"
        jfReq(method, "/Users/" + cfg.userId + "/PlayedItems/" + item.id, function(r) {
            if (r.ok && detailItem && detailItem.id === item.id) {
                var c = Object.assign({}, detailItem)
                c.played = !Boolean(item.played)
                if (c.played) { c.resumeSec = 0; c.progressRatio = 0 }
                detailItem = c
            }
        })
    }

    function buildStreamInfo(itemObj, playSessionId, audioIdx, subIdx, bitrateMbps) {
        var srv = normUrl(cfg.serverUrl)
        var tok = encodeURIComponent(String(cfg.accessToken || ""))
        var iid = itemObj.id
        var msId = encodeURIComponent(String(itemObj.mediaSourceId || iid))
        var ps = encodeURIComponent(playSessionId)
        var playUrl = ""
        var method = "DirectPlay"
        if (bitrateMbps <= 0) {
            playUrl = srv + "/Videos/" + iid + "/stream?Static=true&MediaSourceId=" + msId + "&PlaySessionId=" + ps + "&api_key=" + tok
            if (audioIdx >= 0) playUrl += "&AudioStreamIndex=" + audioIdx
        } else {
            method = "Transcode"
            playUrl = srv + "/Videos/" + iid + "/master.m3u8?MediaSourceId=" + msId + "&PlaySessionId=" + ps + "&VideoCodec=h264&AudioCodec=aac&MaxStreamingBitrate=" + (bitrateMbps * 1000000) + "&api_key=" + tok
            if (audioIdx >= 0) playUrl += "&AudioStreamIndex=" + audioIdx
        }

        var extSubUrl = ""
        if (subIdx >= 0) {
            var subs = itemObj.subtitleStreams || []
            for (var i = 0; i < subs.length; ++i) {
                if (Number(subs[i].index) === Number(subIdx) && (subs[i].isExternal || bitrateMbps > 0)) {
                    var cc = String(subs[i].codec || "").toLowerCase()
                    var ext = (cc === "ass" || cc === "ssa") ? "ass" : ((cc === "vtt" || cc === "webvtt") ? "vtt" : "srt")
                    extSubUrl = srv + "/Videos/" + iid + "/" + msId + "/Subtitles/" + subIdx + "/0/Stream." + ext + "?api_key=" + tok
                    break
                }
            }
        }
        return { playUrl: playUrl, playMethod: method, extSubUrl: extSubUrl }
    }

    function playItem(itemObj, startSecOverride, audioIdx, subIdx, bitrateMbps) {
        if (!itemObj || !itemObj.id || !pluginApi) return
        stopTheme()
        errorMsg = ""
        loading = true
        var iid = itemObj.id
        var uid = cfg.userId
        var srv = normUrl(cfg.serverUrl)

        // Ensure PlaybackInfo is populated (especially when launching straight from Home/Season row)
        jfGet("/Items/" + iid + "/PlaybackInfo?UserId=" + uid, function(pr) {
            var enriched = itemObj
            if (pr.ok && pr.json && pr.json.MediaSources) {
                enriched = normalizeItem({
                    Id: iid,
                    Name: itemObj.name,
                    Type: itemObj.itemType,
                    SeriesName: itemObj.seriesName,
                    SeriesId: itemObj.seriesId,
                    SeasonId: itemObj.seasonId,
                    ParentIndexNumber: itemObj.seasonNum || 0,
                    IndexNumber: itemObj.episodeNum || 0,
                    ProductionYear: itemObj.year,
                    RunTimeTicks: itemObj.durationSec * 10000000.0,
                    MediaSources: pr.json.MediaSources,
                    UserData: { PlaybackPositionTicks: itemObj.resumeSec * 10000000.0 }
                })
                if (!enriched.episodeCode && itemObj.episodeCode) enriched.episodeCode = itemObj.episodeCode
            }

            var playSessionId = "keplr-" + Date.now()
            var chosenBitrate = bitrateMbps !== undefined ? bitrateMbps : selectedBitrateMbps
            var sInfo = buildStreamInfo(enriched, playSessionId, audioIdx, subIdx, chosenBitrate)
            var title = (enriched.seriesName && enriched.episodeCode)
                ? (enriched.seriesName + " — " + enriched.episodeCode + " · " + enriched.name)
                : (enriched.year > 0 ? (enriched.name + " (" + enriched.year + ")") : enriched.name)
            var startAt = startSecOverride !== undefined ? startSecOverride : Number(enriched.resumeSec || 0)

            function continueWithEpisodeList(epSourceList) {
                var queue = []
                var qIdx = 0
                var listForQueue = epSourceList
                if ((!listForQueue || listForQueue.length === 0) && enriched.itemType !== "Episode") {
                    var ctx = root.viewMode === "library" ? root.libraryItems : root.latestItems
                    var filtered = []
                    for (var k = 0; k < ctx.length; ++k) {
                        if (ctx[k] && ctx[k].itemType !== "Series" && ctx[k].itemType !== "Folder" && ctx[k].itemType !== "BoxSet") {
                            filtered.push(ctx[k])
                        }
                    }
                    for (var m = 0; m < filtered.length; ++m) {
                        if (filtered[m].id === iid) {
                            listForQueue = filtered
                            break
                        }
                    }
                }
                if (listForQueue && listForQueue.length > 0) {
                    for (var i = 0; i < listForQueue.length; ++i) {
                        var ep = listForQueue[i]
                        var epInfo = buildStreamInfo(ep, playSessionId, -1, -1, chosenBitrate)
                        var epTitle = (ep.seriesName && ep.episodeCode)
                            ? (ep.seriesName + " — " + ep.episodeCode + " · " + ep.name)
                            : (ep.year > 0 ? (ep.name + " (" + ep.year + ")") : ep.name)
                        if (ep.id === iid) qIdx = queue.length
                        queue.push({
                            url: ep.id === iid ? sInfo.playUrl : epInfo.playUrl,
                            title: epTitle,
                            startAtSec: ep.id === iid ? startAt : 0.0,
                            jellyfinItemId: ep.id,
                            mediaSourceId: ep.mediaSourceId || ep.id,
                            playSessionId: playSessionId,
                            playMethod: ep.id === iid ? sInfo.playMethod : epInfo.playMethod,
                            externalSubUrl: ep.id === iid ? sInfo.extSubUrl : epInfo.extSubUrl
                        })
                    }
                }

                var nextEp = (queue.length > qIdx + 1) ? queue[qIdx + 1] : null

                // Fetch Intro Skipper / MediaSegments cleanly (never delays video startup if server lacks plugin)
                var segments = []
                var segProbes = 3
                function launchWithSegments() {
                    loading = false
                    pluginApi.playMedia({
                        url: sInfo.playUrl,
                        title: title,
                        startAtSec: startAt,
                        queue: queue,
                        queueIndex: qIdx,
                        sessionState: {
                            serverUrl: srv,
                            accessToken: cfg.accessToken,
                            deviceId: cfg.deviceId || "keplr-desktop-jf",
                            itemId: iid,
                            mediaSourceId: enriched.mediaSourceId || iid,
                            playSessionId: playSessionId,
                            playMethod: sInfo.playMethod,
                            playUrl: sInfo.playUrl,
                            externalSubUrl: sInfo.extSubUrl,
                            autoSkipIntro: Boolean(cfg.autoSkipIntro ?? false),
                            segments: segments,
                            queue: queue,
                            nextEpisode: nextEp,
                            startReported: false,
                            subAttached: false
                        }
                    })
                }
                function finishProbe() { if (--segProbes === 0) launchWithSegments() }

                // 1) Jellyfin 10.10+ /MediaSegments
                jfGet("/MediaSegments/" + iid, function(sr) {
                    if (sr.ok && sr.json && sr.json.Items) {
                        for (var i = 0; i < sr.json.Items.length; ++i) {
                            var m = sr.json.Items[i]
                            segments.push({
                                kind: String(m.Type || "Intro"),
                                startSec: Number(m.StartTicks || 0) / 10000000.0,
                                endSec: Number(m.EndTicks || 0) / 10000000.0
                            })
                        }
                    }
                    finishProbe()
                })
                // 2) ConfusedPolarBear/intro-skipper v1+ (/Episode/{id}/IntroSkipperSegments)
                jfGet("/Episode/" + iid + "/IntroSkipperSegments", function(sr) {
                    if (sr.ok && sr.json) {
                        if (sr.json.Introduction && Number(sr.json.Introduction.IntroEnd || 0) > 0) {
                            segments.push({ kind: "Intro", startSec: Number(sr.json.Introduction.IntroStart || 0), endSec: Number(sr.json.Introduction.IntroEnd) })
                        }
                        if (sr.json.Credits && Number(sr.json.Credits.IntroEnd || 0) > 0) {
                            segments.push({ kind: "Outro", startSec: Number(sr.json.Credits.IntroStart || 0), endSec: Number(sr.json.Credits.IntroEnd) })
                        }
                    }
                    finishProbe()
                })
                // 3) Legacy intro-skipper (/Episode/{id}/IntroTimestamps)
                jfGet("/Episode/" + iid + "/IntroTimestamps", function(sr) {
                    if (sr.ok && sr.json && sr.json.Valid && Number(sr.json.IntroEnd || 0) > 0) {
                        segments.push({ kind: "Intro", startSec: Number(sr.json.IntroStart || 0), endSec: Number(sr.json.IntroEnd) })
                    }
                    finishProbe()
                })
            }

            if (enriched.itemType === "Episode" && enriched.seriesId !== "") {
                jfGet("/Shows/" + enriched.seriesId + "/Episodes?UserId=" + uid + "&Fields=Overview,MediaSources,UserData,ImageTags", function(er) {
                    var eps = (er.ok && er.json && er.json.Items) ? er.json.Items.map(normalizeItem) : seasonEpisodes
                    if (eps && eps.length > 0) seasonEpisodes = eps
                    continueWithEpisodeList(eps)
                })
            } else {
                continueWithEpisodeList(enriched.itemType === "Episode" ? seasonEpisodes : [])
            }
        })
    }

    Timer {
        id: qcPollTimer
        interval: 2000
        repeat: true
        onTriggered: {
            if (!root.quickConnectSecret || !root.pluginApi) { stop(); return }
            var srv = root.normUrl(serverUrlField.text.trim())
            root.pluginApi.httpRequest({
                method: "GET",
                url: srv + "/QuickConnect/Connect?secret=" + encodeURIComponent(root.quickConnectSecret),
                headers: root.authHeaders("")
            }, function(r) {
                if (r.ok && r.json && r.json.Authenticated) {
                    qcPollTimer.stop()
                    root.pluginApi.httpRequest({
                        method: "POST",
                        url: srv + "/Users/AuthenticateWithQuickConnect",
                        headers: root.authHeaders(""),
                        body: { Secret: root.quickConnectSecret }
                    }, function(ar) {
                        if (ar.ok && ar.json && ar.json.AccessToken) root.completeSignIn(srv, ar.json)
                    })
                }
            })
        }
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: 18
        spacing: 12

        // Top Navigation Bar
        RowLayout {
            Layout.fillWidth: true
            spacing: 8

            KeplrButton {
                objectName: "jellyfinBackBtn"
                visible: root.connected && (root.viewMode !== "home" || root.viewStack.length > 0)
                text: "← Back"
                onClicked: root.navigateBack()
            }
            KeplrIcon { name: "jellyfin"; size: 20; iconColor: KeplrTheme.accentPrimary }
            Text { text: "Jellyfin"; color: KeplrTheme.textPrimary; font.pixelSize: 16; font.bold: true }
            Text {
                visible: root.connected
                text: "· " + (root.cfg.serverName || root.cfg.serverUrl) + " (" + root.cfg.username + ")"
                color: KeplrTheme.textSecondary
                font.pixelSize: 12
                elide: Text.ElideRight
            }

            KeplrButton {
                visible: root.connected
                text: "Home"
                variant: root.viewMode === "home" ? "primary" : "ghost"
                onClicked: { root.viewStack = []; root.loadHome() }
            }
            KeplrButton {
                visible: root.connected
                text: "Library"
                variant: root.viewMode === "library" ? "primary" : "ghost"
                onClicked: root.openLibrary("", "All Media", false)
            }
            KeplrButton {
                visible: root.connected
                text: "Settings"
                variant: root.viewMode === "settings" ? "primary" : "ghost"
                onClicked: { root.stopTheme(); root.viewMode = "settings" }
            }

            Item { Layout.fillWidth: true }

            KeplrTextField {
                id: searchInput
                objectName: "jellyfinSearchField"
                visible: root.connected
                Layout.preferredWidth: 210
                placeholderText: "Search Jellyfin…"
                onAccepted: {
                    root.searchQuery = text.trim()
                    root.openLibrary("", root.searchQuery ? ("Search: " + root.searchQuery) : "All Media", false)
                }
            }
            KeplrButton {
                visible: root.connected
                text: "Search"
                onClicked: {
                    root.searchQuery = searchInput.text.trim()
                    root.openLibrary("", root.searchQuery ? ("Search: " + root.searchQuery) : "All Media", false)
                }
            }
            KeplrButton {
                objectName: "jellyfinReturnPlayerBtn"
                visible: Boolean(keplr.playback.hasMedia)
                text: "▶ Return to Player"
                variant: "primary"
                onClicked: root.pluginApi.closeWorkspace()
            }
            KeplrButton {
                objectName: "jellyfinCloseBtn"
                text: "Close"
                onClicked: { root.stopTheme(); root.pluginApi.closeWorkspace() }
            }
        }

        // Error / Status Banner
        Rectangle {
            visible: root.errorMsg.length > 0 || root.infoMsg.length > 0
            Layout.fillWidth: true
            height: bannerLbl.implicitHeight + 14
            radius: 8
            color: root.errorMsg.length > 0 ? Qt.rgba(0.92, 0.25, 0.25, 0.16) : Qt.rgba(0.16, 0.68, 0.45, 0.16)
            border.color: root.errorMsg.length > 0 ? "#EF4444" : "#10B981"
            border.width: 1
            Text {
                id: bannerLbl
                anchors.fill: parent
                anchors.margins: 7
                text: root.errorMsg.length > 0 ? root.errorMsg : root.infoMsg
                color: KeplrTheme.textPrimary
                font.pixelSize: 12
                wrapMode: Text.Wrap
            }
        }

        // SIGN-IN CARD
        Item {
            visible: !root.connected
            Layout.fillWidth: true
            Layout.fillHeight: true

            Rectangle {
                anchors.centerIn: parent
                width: Math.min(parent.width - 40, 480)
                height: loginCol.implicitHeight + 40
                radius: KeplrTheme.glassCornerRadius
                color: KeplrTheme.glassElevatedColor
                border.color: KeplrTheme.glassBorderColor
                border.width: 1

                ColumnLayout {
                    id: loginCol
                    anchors.fill: parent
                    anchors.margins: 20
                    spacing: 10

                    Text { text: "Connect to Jellyfin Server"; color: KeplrTheme.textPrimary; font.pixelSize: 16; font.bold: true }
                    Text { text: "Server URL"; color: KeplrTheme.textSecondary; font.pixelSize: 12 }
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8
                        KeplrTextField {
                            id: serverUrlField
                            objectName: "jellyfinServerField"
                            Layout.fillWidth: true
                            placeholderText: "http://192.168.1.50:8096 or https://media.example.com"
                            onAccepted: root.testServer()
                        }
                        KeplrButton { objectName: "jellyfinTestBtn"; text: "Test"; onClicked: root.testServer() }
                    }
                    Text { text: "Username"; color: KeplrTheme.textSecondary; font.pixelSize: 12 }
                    KeplrTextField { id: usernameField; objectName: "jellyfinUserField"; Layout.fillWidth: true; placeholderText: "Username" }
                    Text { text: "Password"; color: KeplrTheme.textSecondary; font.pixelSize: 12 }
                    KeplrTextField {
                        id: passwordField
                        objectName: "jellyfinPassField"
                        Layout.fillWidth: true
                        placeholderText: "Password"
                        echoMode: TextInput.Password
                        onAccepted: root.loginPassword()
                    }
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8
                        KeplrButton { objectName: "jellyfinQuickConnectBtn"; text: "Quick Connect"; onClicked: root.startQuickConnect() }
                        Item { Layout.fillWidth: true }
                        KeplrButton {
                            objectName: "jellyfinSignInBtn"
                            text: root.loading ? "Connecting…" : "Sign In"
                            variant: "primary"
                            enabled: !root.loading && serverUrlField.text.trim().length > 0 && usernameField.text.trim().length > 0
                            onClicked: root.loginPassword()
                        }
                    }
                    Rectangle {
                        visible: root.quickConnectCode.length > 0
                        Layout.fillWidth: true
                        height: 36
                        radius: 8
                        color: KeplrTheme.glassSurfaceColor
                        border.color: KeplrTheme.accentPrimary
                        Text {
                            anchors.centerIn: parent
                            text: "Quick Connect Code:  " + root.quickConnectCode
                            color: KeplrTheme.accentPrimary
                            font.pixelSize: 13
                            font.bold: true
                        }
                    }
                }
            }
        }

        // HOME VIEW (Hero + Libraries + Continue Watching + Next Up + Latest)
        ScrollView {
            visible: root.connected && root.viewMode === "home"
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true

            ColumnLayout {
                width: root.width - 42
                spacing: 16

                // Featured Hero Banner
                Rectangle {
                    visible: root.heroItem !== null
                    Layout.fillWidth: true
                    height: 210
                    radius: 12
                    clip: true
                    color: KeplrTheme.glassElevatedColor
                    border.color: KeplrTheme.glassBorderColor
                    border.width: 1

                    Image {
                        anchors.fill: parent
                        source: root.heroItem ? (root.heroItem.backdropUrl || root.heroItem.posterUrl) : ""
                        fillMode: Image.PreserveAspectCrop
                        opacity: 0.45
                        asynchronous: true
                    }
                    Rectangle {
                        anchors.fill: parent
                        gradient: Gradient {
                            orientation: Gradient.Horizontal
                            GradientStop { position: 0.0; color: Qt.rgba(0.06, 0.07, 0.09, 0.92) }
                            GradientStop { position: 0.65; color: Qt.rgba(0.06, 0.07, 0.09, 0.55) }
                            GradientStop { position: 1.0; color: Qt.rgba(0.06, 0.07, 0.09, 0.15) }
                        }
                    }

                    ColumnLayout {
                        anchors.fill: parent
                        anchors.margins: 20
                        spacing: 6
                        Text {
                            text: root.heroItem ? root.heroItem.name : ""
                            color: "#FFFFFF"
                            font.pixelSize: 22
                            font.bold: true
                            elide: Text.ElideRight
                            Layout.fillWidth: true
                        }
                        Text {
                            text: root.heroItem ? (root.heroItem.subtitle || "") : ""
                            color: KeplrTheme.accentPrimary
                            font.pixelSize: 12
                            font.bold: true
                        }
                        Text {
                            Layout.maximumWidth: 620
                            text: root.heroItem ? (root.heroItem.overview || "") : ""
                            color: "#E5E7EB"
                            font.pixelSize: 12
                            wrapMode: Text.Wrap
                            maximumLineCount: 3
                            elide: Text.ElideRight
                        }
                        Item { Layout.fillHeight: true }
                        RowLayout {
                            spacing: 8
                            KeplrButton {
                                visible: root.heroItem && root.heroItem.itemType !== "Series"
                                text: (root.heroItem && root.heroItem.resumeSec > 10) ? ("▶ Resume (" + keplr.formatDuration(root.heroItem.resumeSec) + ")") : "▶ Play"
                                variant: "primary"
                                onClicked: root.playItem(root.heroItem, undefined, -1, -1, root.selectedBitrateMbps)
                            }
                            KeplrButton {
                                text: "Details"
                                onClicked: root.openItemDetails(root.heroItem)
                            }
                        }
                    }
                }

                // Libraries Strip
                Text { visible: root.libraries.length > 0; text: "My Libraries"; color: KeplrTheme.textPrimary; font.pixelSize: 14; font.bold: true }
                Flow {
                    visible: root.libraries.length > 0
                    Layout.fillWidth: true
                    spacing: 10
                    Repeater {
                        model: root.libraries
                        Rectangle {
                            width: 165; height: 52; radius: 10
                            color: lm.containsMouse ? KeplrTheme.rawBgHover : KeplrTheme.glassElevatedColor
                            border.color: KeplrTheme.glassBorderColor
                            RowLayout {
                                anchors.fill: parent; anchors.margins: 10; spacing: 8
                                KeplrIcon { name: "folder"; size: 16; iconColor: KeplrTheme.accentPrimary }
                                Text { Layout.fillWidth: true; text: modelData.name; color: KeplrTheme.textPrimary; font.pixelSize: 13; font.bold: true; elide: Text.ElideRight }
                            }
                            MouseArea { id: lm; objectName: "jellyfinLibCard_" + index; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.openLibrary(modelData.id, modelData.name, true, modelData.collectionType) }
                        }
                    }
                }

                // Continue Watching
                Text { visible: root.continueWatching.length > 0; text: "Continue Watching"; color: KeplrTheme.textPrimary; font.pixelSize: 14; font.bold: true }
                ListView {
                    visible: root.continueWatching.length > 0
                    Layout.fillWidth: true
                    Layout.preferredHeight: 186
                    orientation: ListView.Horizontal
                    spacing: 12
                    clip: true
                    model: root.continueWatching
                    delegate: Rectangle {
                        width: 244; height: 180; radius: 10
                        color: cwm.containsMouse ? KeplrTheme.rawBgHover : KeplrTheme.glassElevatedColor
                        border.color: KeplrTheme.glassBorderColor
                        ColumnLayout {
                            anchors.fill: parent; anchors.margins: 8; spacing: 5
                            Rectangle {
                                Layout.fillWidth: true; Layout.preferredHeight: 114; radius: 7; clip: true; color: KeplrTheme.rawBgBase
                                Image { anchors.fill: parent; source: modelData.backdropUrl || modelData.posterUrl; fillMode: Image.PreserveAspectCrop; asynchronous: true }
                                Rectangle {
                                    anchors.left: parent.left; anchors.right: parent.right; anchors.bottom: parent.bottom; height: 4; color: Qt.rgba(0,0,0,0.55)
                                    Rectangle { width: parent.width * Number(modelData.progressRatio || 0); height: parent.height; color: KeplrTheme.accentPrimary }
                                }
                            }
                            Text { Layout.fillWidth: true; text: modelData.name; color: KeplrTheme.textPrimary; font.pixelSize: 12; font.bold: true; elide: Text.ElideRight }
                            Text { Layout.fillWidth: true; text: modelData.subtitle || ""; color: KeplrTheme.textSecondary; font.pixelSize: 11; elide: Text.ElideRight }
                        }
                        MouseArea { id: cwm; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.openItemDetails(modelData) }
                    }
                }

                // Next Up
                Text { visible: root.nextUp.length > 0; text: "Next Up"; color: KeplrTheme.textPrimary; font.pixelSize: 14; font.bold: true }
                ListView {
                    visible: root.nextUp.length > 0
                    Layout.fillWidth: true
                    Layout.preferredHeight: 186
                    orientation: ListView.Horizontal
                    spacing: 12
                    clip: true
                    model: root.nextUp
                    delegate: Rectangle {
                        width: 244; height: 180; radius: 10
                        color: num.containsMouse ? KeplrTheme.rawBgHover : KeplrTheme.glassElevatedColor
                        border.color: KeplrTheme.glassBorderColor
                        ColumnLayout {
                            anchors.fill: parent; anchors.margins: 8; spacing: 5
                            Rectangle {
                                Layout.fillWidth: true; Layout.preferredHeight: 114; radius: 7; clip: true; color: KeplrTheme.rawBgBase
                                Image { anchors.fill: parent; source: modelData.backdropUrl || modelData.posterUrl; fillMode: Image.PreserveAspectCrop; asynchronous: true }
                            }
                            Text { Layout.fillWidth: true; text: modelData.name; color: KeplrTheme.textPrimary; font.pixelSize: 12; font.bold: true; elide: Text.ElideRight }
                            Text { Layout.fillWidth: true; text: modelData.subtitle || ""; color: KeplrTheme.textSecondary; font.pixelSize: 11; elide: Text.ElideRight }
                        }
                        MouseArea { id: num; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.openItemDetails(modelData) }
                    }
                }

                // Latest Media
                Text { visible: root.latestItems.length > 0; text: "Latest Media"; color: KeplrTheme.textPrimary; font.pixelSize: 14; font.bold: true }
                Flow {
                    visible: root.latestItems.length > 0
                    Layout.fillWidth: true
                    spacing: 12
                    Repeater {
                        model: root.latestItems
                        Rectangle {
                            width: 156; height: 256; radius: 10
                            color: ltm.containsMouse ? KeplrTheme.rawBgHover : KeplrTheme.glassElevatedColor
                            border.color: KeplrTheme.glassBorderColor
                            ColumnLayout {
                                anchors.fill: parent; anchors.margins: 8; spacing: 5
                                Rectangle {
                                    Layout.fillWidth: true; Layout.fillHeight: true; radius: 7; clip: true; color: KeplrTheme.rawBgBase
                                    Image { anchors.fill: parent; source: modelData.posterUrl; fillMode: Image.PreserveAspectCrop; asynchronous: true }
                                    Rectangle {
                                        visible: Boolean(modelData.played)
                                        anchors.top: parent.top; anchors.right: parent.right; anchors.margins: 6; width: 22; height: 22; radius: 11; color: KeplrTheme.accentPrimary
                                        KeplrIcon { anchors.centerIn: parent; name: "check"; size: 12; iconColor: "#FFFFFF" }
                                    }
                                }
                                Text { Layout.fillWidth: true; text: modelData.name; color: KeplrTheme.textPrimary; font.pixelSize: 12; font.bold: true; elide: Text.ElideRight }
                                Text { Layout.fillWidth: true; text: modelData.subtitle || ""; color: KeplrTheme.textSecondary; font.pixelSize: 11; elide: Text.ElideRight }
                            }
                            MouseArea { id: ltm; objectName: "jellyfinLatestCard_" + index; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.openItemDetails(modelData) }
                        }
                    }
                }
            }
        }

        // LIBRARY GRID
        ColumnLayout {
            visible: root.connected && root.viewMode === "library"
            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: 10

            RowLayout {
                Layout.fillWidth: true
                spacing: 8
                Text { text: root.activeLibraryTitle + " (" + root.libraryTotal + ")"; color: KeplrTheme.textPrimary; font.pixelSize: 14; font.bold: true }
                Item { Layout.fillWidth: true }
                Repeater {
                    model: [["all", "All"], ["movies", "Movies"], ["series", "Series"], ["collections", "Collections"], ["unwatched", "Unwatched"], ["favorites", "Favorites"]]
                    KeplrButton {
                        text: modelData[1]
                        variant: root.activeFilter === modelData[0] ? "primary" : "ghost"
                        onClicked: { root.activeFilter = modelData[0]; root.fetchLibraryItems() }
                    }
                }
                KeplrComboBox {
                    Layout.preferredWidth: 145
                    model: ["Recently Added", "Name A-Z", "Release Year", "Rating"]
                    onActivated: function(idx) {
                        root.activeSort = idx === 1 ? "name" : (idx === 2 ? "year" : (idx === 3 ? "rating" : "recent"))
                        root.fetchLibraryItems()
                    }
                }
            }

            GridView {
                Layout.fillWidth: true
                Layout.fillHeight: true
                clip: true
                cellWidth: 172
                cellHeight: 274
                model: root.libraryItems
                delegate: Item {
                    width: 172; height: 274
                    Rectangle {
                        anchors.fill: parent; anchors.margins: 6; radius: 10
                        color: gm.containsMouse ? KeplrTheme.rawBgHover : KeplrTheme.glassElevatedColor
                        border.color: KeplrTheme.glassBorderColor
                        ColumnLayout {
                            anchors.fill: parent; anchors.margins: 8; spacing: 5
                            Rectangle {
                                Layout.fillWidth: true; Layout.fillHeight: true; radius: 7; clip: true; color: KeplrTheme.rawBgBase
                                Image { anchors.fill: parent; source: modelData.posterUrl; fillMode: Image.PreserveAspectCrop; asynchronous: true }
                                Rectangle {
                                    visible: Boolean(modelData.played)
                                    anchors.top: parent.top; anchors.right: parent.right; anchors.margins: 6; width: 22; height: 22; radius: 11; color: KeplrTheme.accentPrimary
                                    KeplrIcon { anchors.centerIn: parent; name: "check"; size: 12; iconColor: "#FFFFFF" }
                                }
                            }
                            Text { Layout.fillWidth: true; text: modelData.name; color: KeplrTheme.textPrimary; font.pixelSize: 12; font.bold: true; elide: Text.ElideRight }
                            Text { Layout.fillWidth: true; text: modelData.subtitle || ""; color: KeplrTheme.textSecondary; font.pixelSize: 11; elide: Text.ElideRight }
                        }
                        MouseArea { id: gm; objectName: "jellyfinGridCard_" + index; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.openItemDetails(modelData) }
                    }
                }
            }
        }

        // ITEM DETAILS + SEASONS / EPISODES + CHAPTERS + THEME AUDIO
        ScrollView {
            visible: root.connected && root.viewMode === "details" && root.detailItem !== null
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true

            ColumnLayout {
                width: root.width - 42
                spacing: 16

                Rectangle {
                    Layout.fillWidth: true
                    height: Math.max(250, heroRow.implicitHeight + 32)
                    radius: 12
                    clip: true
                    color: KeplrTheme.glassElevatedColor
                    border.color: KeplrTheme.glassBorderColor

                    Image {
                        anchors.fill: parent
                        source: root.detailItem ? (root.detailItem.backdropUrl || "") : ""
                        fillMode: Image.PreserveAspectCrop
                        opacity: 0.25
                        asynchronous: true
                    }

                    RowLayout {
                        id: heroRow
                        anchors.fill: parent
                        anchors.margins: 16
                        spacing: 18

                        Rectangle {
                            Layout.preferredWidth: 150
                            Layout.preferredHeight: 220
                            radius: 8
                            clip: true
                            color: KeplrTheme.rawBgBase
                            Image { anchors.fill: parent; source: root.detailItem ? (root.detailItem.posterUrl || "") : ""; fillMode: Image.PreserveAspectCrop; asynchronous: true }
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 8
                            Text { Layout.fillWidth: true; text: root.detailItem ? root.detailItem.name : ""; color: KeplrTheme.textPrimary; font.pixelSize: 20; font.bold: true; wrapMode: Text.Wrap }
                            Text {
                                Layout.fillWidth: true
                                text: {
                                    if (!root.detailItem) return ""
                                    var p = []
                                    if (root.detailItem.subtitle) p.push(root.detailItem.subtitle)
                                    if (root.detailItem.officialRating) p.push(root.detailItem.officialRating)
                                    if (root.detailItem.rating > 0) p.push("★ " + root.detailItem.rating)
                                    if (root.detailItem.resolutionLabel) p.push(root.detailItem.resolutionLabel)
                                    if (root.detailItem.videoCodec) p.push(root.detailItem.videoCodec)
                                    if ((root.detailItem.genres || []).length > 0) p.push(root.detailItem.genres.slice(0, 3).join(", "))
                                    return p.join("  ·  ")
                                }
                                color: KeplrTheme.accentPrimary
                                font.pixelSize: 12
                                font.bold: true
                                wrapMode: Text.Wrap
                            }
                            Text {
                                Layout.fillWidth: true
                                text: root.detailItem ? (root.detailItem.overview || "") : ""
                                color: KeplrTheme.textSecondary
                                font.pixelSize: 13
                                wrapMode: Text.Wrap
                                maximumLineCount: 4
                                elide: Text.ElideRight
                            }
                            Text {
                                visible: root.detailItem && (root.detailItem.people || []).length > 0
                                Layout.fillWidth: true
                                text: root.detailItem ? ("Cast: " + (root.detailItem.people || []).join(", ")) : ""
                                color: KeplrTheme.textMuted
                                font.pixelSize: 12
                                elide: Text.ElideRight
                            }

                            Flow {
                                visible: root.detailItem && root.detailItem.itemType !== "Series"
                                Layout.fillWidth: true
                                spacing: 8

                                KeplrComboBox {
                                    width: 200
                                    visible: root.detailItem && (root.detailItem.audioStreams || []).length > 0
                                    model: (root.detailItem && root.detailItem.audioStreams) ? root.detailItem.audioStreams.map(function(s) { return s.label }) : []
                                    onActivated: function(idx) {
                                        var arr = root.detailItem.audioStreams || []
                                        if (idx >= 0 && idx < arr.length) root.selectedAudioIdx = Number(arr[idx].index)
                                    }
                                }
                                KeplrComboBox {
                                    width: 200
                                    model: {
                                        var a = ["No Subtitle"]
                                        var s = root.detailItem ? (root.detailItem.subtitleStreams || []) : []
                                        for (var i = 0; i < s.length; ++i) a.push(s[i].label)
                                        return a
                                    }
                                    onActivated: function(idx) {
                                        if (idx <= 0) { root.selectedSubIdx = -1; return }
                                        var s = root.detailItem.subtitleStreams || []
                                        if (idx - 1 < s.length) root.selectedSubIdx = Number(s[idx - 1].index)
                                    }
                                }
                                KeplrComboBox {
                                    width: 170
                                    model: ["Direct Play (Original)", "1080p · 20 Mbps", "720p · 8 Mbps", "480p · 3 Mbps"]
                                    currentIndex: root.selectedBitrateMbps === 20 ? 1 : (root.selectedBitrateMbps === 8 ? 2 : (root.selectedBitrateMbps === 3 ? 3 : 0))
                                    onActivated: function(idx) {
                                        root.selectedBitrateMbps = idx === 1 ? 20 : (idx === 2 ? 8 : (idx === 3 ? 3 : 0))
                                        root.pluginApi.mergeConfig({ preferredBitrateMbps: root.selectedBitrateMbps })
                                    }
                                }
                            }

                            Flow {
                                Layout.fillWidth: true
                                spacing: 8
                                KeplrButton {
                                    objectName: "jellyfinPlayBtn"
                                    visible: root.detailItem && root.detailItem.itemType !== "Series"
                                    text: (root.detailItem && root.detailItem.resumeSec > 10) ? ("▶ Resume (" + keplr.formatDuration(root.detailItem.resumeSec) + ")") : "▶ Play in Keplr"
                                    variant: "primary"
                                    onClicked: root.playItem(root.detailItem, undefined, root.selectedAudioIdx, root.selectedSubIdx, root.selectedBitrateMbps)
                                }
                                KeplrButton {
                                    visible: root.detailItem && root.detailItem.itemType !== "Series" && root.detailItem.resumeSec > 10
                                    text: "Play from Start"
                                    onClicked: root.playItem(root.detailItem, 0, root.selectedAudioIdx, root.selectedSubIdx, root.selectedBitrateMbps)
                                }
                                KeplrButton {
                                    text: (root.detailItem && root.detailItem.isFavorite) ? "♥ Favorited" : "♡ Favorite"
                                    onClicked: root.toggleFavorite(root.detailItem)
                                }
                                KeplrButton {
                                    text: (root.detailItem && root.detailItem.played) ? "✓ Watched" : "Mark Watched"
                                    onClicked: root.togglePlayed(root.detailItem)
                                }
                                KeplrButton {
                                    objectName: "jfThemeToggleBtn"
                                    visible: root.activeThemeUrl !== ""
                                    text: root.themePlaying ? "♪ Theme Playing (Mute)" : "♪ Play Theme"
                                    onClicked: root.toggleThemeMute()
                                }
                            }
                        }
                    }
                }

                // Chapters Strip
                Text { visible: root.detailItem && (root.detailItem.chapters || []).length > 0; text: "Chapters"; color: KeplrTheme.textPrimary; font.pixelSize: 13; font.bold: true }
                Flow {
                    visible: root.detailItem && (root.detailItem.chapters || []).length > 0
                    Layout.fillWidth: true
                    spacing: 6
                    Repeater {
                        model: root.detailItem ? (root.detailItem.chapters || []) : []
                        KeplrButton {
                            text: modelData.name + " (" + keplr.formatDuration(modelData.startSec) + ")"
                            onClicked: root.playItem(root.detailItem, modelData.startSec, root.selectedAudioIdx, root.selectedSubIdx, root.selectedBitrateMbps)
                        }
                    }
                }

                // Seasons & Episodes
                RowLayout {
                    visible: root.seasons.length > 0
                    Layout.fillWidth: true
                    spacing: 8
                    Text { text: "Seasons:"; color: KeplrTheme.textSecondary; font.pixelSize: 13; font.bold: true }
                    Repeater {
                        model: root.seasons
                        KeplrButton {
                            text: modelData.name
                            variant: root.activeSeasonId === modelData.id ? "primary" : "ghost"
                            onClicked: root.loadSeasonEpisodes(root.detailItem.id, modelData.id)
                        }
                    }
                }

                ColumnLayout {
                    visible: root.seasonEpisodes.length > 0
                    Layout.fillWidth: true
                    spacing: 8
                    Repeater {
                        model: root.seasonEpisodes
                        Rectangle {
                            Layout.fillWidth: true
                            height: 92
                            radius: 10
                            color: epm.containsMouse ? KeplrTheme.rawBgHover : KeplrTheme.glassElevatedColor
                            border.color: KeplrTheme.glassBorderColor
                            RowLayout {
                                anchors.fill: parent; anchors.margins: 10; spacing: 12
                                Rectangle {
                                    Layout.preferredWidth: 128; Layout.fillHeight: true; radius: 6; clip: true; color: KeplrTheme.rawBgBase
                                    Image { anchors.fill: parent; source: modelData.thumbUrl || modelData.posterUrl; fillMode: Image.PreserveAspectCrop; asynchronous: true }
                                }
                                ColumnLayout {
                                    Layout.fillWidth: true; spacing: 3
                                    Text { Layout.fillWidth: true; text: (modelData.episodeCode ? modelData.episodeCode + " · " : "") + modelData.name; color: KeplrTheme.textPrimary; font.pixelSize: 13; font.bold: true; elide: Text.ElideRight }
                                    Text { Layout.fillWidth: true; text: modelData.overview || ""; color: KeplrTheme.textSecondary; font.pixelSize: 12; wrapMode: Text.Wrap; maximumLineCount: 2; elide: Text.ElideRight }
                                }
                                KeplrButton {
                                    objectName: "jellyfinEpPlayBtn_" + index
                                    text: Number(modelData.resumeSec || 0) > 10 ? "Resume" : "▶ Play"
                                    variant: "primary"
                                    onClicked: root.playItem(modelData, undefined, -1, -1, root.selectedBitrateMbps)
                                }
                            }
                            MouseArea { id: epm; anchors.fill: parent; hoverEnabled: true; z: -1; onClicked: root.openItemDetails(modelData) }
                        }
                    }
                }
            }
        }

        // JELLYFIN PLUGIN SETTINGS VIEW
        ScrollView {
            visible: root.connected && root.viewMode === "settings"
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true

            ColumnLayout {
                width: Math.min(root.width - 42, 620)
                spacing: 14

                Text { text: "Jellyfin Plugin Preferences"; color: KeplrTheme.textPrimary; font.pixelSize: 16; font.bold: true }

                KeplrCheckBox {
                    text: "Auto-skip Intro segments detected by Jellyfin Intro Skipper"
                    checked: Boolean(root.cfg.autoSkipIntro ?? false)
                    onToggled: { root.pluginApi.mergeConfig({ autoSkipIntro: checked }); root.reloadConfig() }
                }

                KeplrCheckBox {
                    text: "Enable Theme Player (play series/movie theme music while browsing details)"
                    checked: Boolean(root.cfg.themeMusicEnabled ?? true)
                    onToggled: {
                        root.pluginApi.mergeConfig({ themeMusicEnabled: checked })
                        if (!checked) root.stopTheme()
                        root.reloadConfig()
                    }
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 12
                    Text { text: "Theme Music Volume (" + Math.round(Number(root.cfg.themeMusicVolume ?? 35)) + "%)"; color: KeplrTheme.textSecondary; font.pixelSize: 13; Layout.preferredWidth: 190 }
                    KeplrSlider {
                        Layout.fillWidth: true
                        from: 0; to: 100; stepSize: 5
                        value: Number(root.cfg.themeMusicVolume ?? 35)
                        onMoved: {
                            root.pluginApi.setThemeVolume(value)
                            root.pluginApi.mergeConfig({ themeMusicVolume: Math.round(value) })
                        }
                    }
                }

                RowLayout {
                    spacing: 10
                    KeplrButton {
                        objectName: "jellyfinSignOutBtn"
                        text: "Sign Out / Switch Server"
                        onClicked: root.signOut()
                    }
                }
            }
        }
    }
}
