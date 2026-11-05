import Foundation

// Compiled with Toplet/models/YouTubeVideo.swift by local/tests/run.sh.
var failures = 0
func check(_ text: String, _ id: String?, start: Int = 0) {
    let video = YouTubeVideo.parse(text)
    guard video?.id == id, (video?.start ?? 0) == start else {
        print("FAIL \(text): got \(String(describing: video))")
        failures += 1
        return
    }
}

let id = "jNQXAC9IVRw"
check(id, id)
check("  \(id)\n", id)
check("https://www.youtube.com/watch?v=\(id)", id)
check("http://youtube.com/watch?list=PL1&v=\(id)&index=2", id)
check("https://m.youtube.com/watch?v=\(id)", id)
check("https://music.youtube.com/watch?v=\(id)", id)
check("www.youtube.com/watch?v=\(id)", id)
check("https://youtu.be/\(id)", id)
check("youtu.be/\(id)?si=abc", id)
check("https://www.youtube.com/shorts/\(id)", id)
check("https://www.youtube.com/live/\(id)", id)
check("https://www.youtube.com/embed/\(id)", id)
check("https://www.youtube-nocookie.com/embed/\(id)", id)
check("HTTPS://WWW.YOUTUBE.COM/watch?v=\(id)", id)
check("https://youtu.be/\(id)?t=90", id, start: 90)
check("https://youtu.be/\(id)?t=90s", id, start: 90)
check("https://www.youtube.com/watch?v=\(id)&t=1h2m3s", id, start: 3723)
check("https://www.youtube.com/embed/\(id)?start=15", id, start: 15)
check("https://youtu.be/\(id)?t=nonsense", id)
check("https://youtu.be/\(id)?t=-5", id)
check("https://youtu.be/\(id)?t=9999999999999999h", id)
check("https://youtu.be/\(id)?t=99999999999999999999999999", id)
check("https://youtu.be/\(id)?t=9223372036854775807", id, start: 31_536_000)
check("https://youtu.be/\(id)?t=31536000h31536000h", id, start: 31_536_000)

check("", nil)
check("hello world", nil)
check("https://www.youtube.com/", nil)
check("https://www.youtube.com/watch", nil)
check("https://www.youtube.com/watch?v=short", nil)
check("https://www.youtube.com/watch?v=\(id)x", nil)
check("https://www.youtube.com/channel/UC12345678901", nil)
check("https://evil.example/watch?v=\(id)", nil)
check("https://youtube.com.evil.example/watch?v=\(id)", nil)
check("https://evil.example/youtu.be/\(id)", nil)
check("javascript:alert(1)//youtu.be/\(id)", nil)
check("file:///youtu.be/\(id)", nil)
check("https://youtu.be/../../etc/passwd", nil)

let video = YouTubeVideo(id: id, start: 7)
if video.embedURL.absoluteString != "https://www.youtube.com/embed/\(id)?autoplay=1&playsinline=1&rel=0&start=7" { print("FAIL embed URL"); failures += 1 }
if video.watchURL.absoluteString != "https://www.youtube.com/watch?v=\(id)&t=7" { print("FAIL watch URL"); failures += 1 }

if failures > 0 { print("\(failures) failed"); exit(1) }
print("YouTubeVideo tests passed")
