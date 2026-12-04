import com.askodox.askodox.CleanVoice
import kotlin.math.PI
import kotlin.math.sin
import kotlin.math.sqrt
import kotlin.random.Random
import kotlin.system.exitProcess

// Creator Camera noise filter (owner 2026-12-04: "noise cancellation kuda avaledu"): the ASKODOX part must take away
// fan / traffic rumble and the hiss between words, and leave a voice as it is.

private var failed = 0

private fun check(name: String, ok: Boolean, detail: String = "") {
    if (ok) println("PASS $name") else { failed++; println("FAIL $name $detail") }
}

private fun rms(a: ShortArray): Double = sqrt(a.sumOf { it.toDouble() * it } / a.size)

private const val RATE = 48000
private const val FRAME = RATE / 50

/** Runs [seconds] of [make] (sample index -> value) through [clean]; returns input and output RMS of the last second. */
private fun run(clean: CleanVoice, seconds: Double, make: (Int) -> Double): Pair<Double, Double> {
    val total = (seconds * RATE).toInt()
    val lastIn = ArrayList<Short>()
    val lastOut = ArrayList<Short>()
    var i = 0
    while (i < total) {
        val f = ShortArray(FRAME) { k -> make(i + k).toInt().coerceIn(-32768, 32767).toShort() }
        val copy = f.copyOf()
        clean.process(f, FRAME)
        if (i >= total - RATE) {
            copy.forEach { lastIn.add(it) }
            f.forEach { lastOut.add(it) }
        }
        i += FRAME
    }
    return rms(lastIn.toShortArray()) to rms(lastOut.toShortArray())
}

fun main() {
    // Rumble (fan / bike engine) at 40 Hz: mostly gone.
    run {
        val (input, output) = run(CleanVoice(RATE), 2.0) { n -> 8000 * sin(2 * PI * 40 * n / RATE) }
        check("rumble 40 Hz is cut", output < input * 0.2, "in=$input out=$output")
    }
    // Hiss alone (nobody speaking): turned down, never to silence.
    run {
        val rnd = Random(7)
        val (input, output) = run(CleanVoice(RATE), 3.0) { _ -> rnd.nextDouble(-600.0, 600.0) }
        check("hiss between words is turned down", output < input * 0.3, "in=$input out=$output")
        check("never full silence", output > 0.0)
    }
    // A voice (1 kHz, loud) after a quiet room: passes almost untouched.
    run {
        val rnd = Random(11)
        val clean = CleanVoice(RATE)
        run(clean, 2.0) { _ -> rnd.nextDouble(-300.0, 300.0) }
        val (input, output) = run(clean, 1.5) { n -> 6000 * sin(2 * PI * 1000 * n / RATE) + rnd.nextDouble(-300.0, 300.0) }
        check("voice passes", output > input * 0.85, "in=$input out=$output")
    }
    // Long talking (syllables with short gaps, a noisy room) does not become "the noise".
    run {
        val rnd = Random(3)
        val clean = CleanVoice(RATE)
        val (input, output) = run(clean, 8.0) { n ->
            val inWord = (n % (RATE * 3 / 10)) < RATE / 4
            (if (inWord) 5000 * sin(2 * PI * 700 * n / RATE) else 0.0) + rnd.nextDouble(-250.0, 250.0)
        }
        check("long speech stays", output > input * 0.8, "in=$input out=$output")
    }
    // Speaking from the very first moment (no quiet before): the start is not taken for noise.
    run {
        val (input, output) = run(CleanVoice(RATE), 0.5) { n -> 5000 * sin(2 * PI * 700 * n / RATE) }
        check("speech at the start stays", output > input * 0.85, "in=$input out=$output")
    }
    // Gain rule.
    check("gain loud", CleanVoice.gainFor(400.0, 100.0) == 1.0)
    check("gain quiet", CleanVoice.gainFor(120.0, 100.0) == CleanVoice.QUIET_GAIN)
    val mid = CleanVoice.gainFor(240.0, 100.0)
    check("gain between", mid > CleanVoice.QUIET_GAIN && mid < 1.0, "mid=$mid")
    check("no floor yet = untouched", CleanVoice.gainFor(50.0, 0.0) == 1.0)
    // Empty / short input never breaks.
    CleanVoice(16000).process(ShortArray(0), 0)
    CleanVoice(16000).process(ShortArray(5), 99)
    check("odd sizes do not crash", true)

    if (failed > 0) {
        println("$failed failed")
        exitProcess(1)
    }
    println("all passed")
}
