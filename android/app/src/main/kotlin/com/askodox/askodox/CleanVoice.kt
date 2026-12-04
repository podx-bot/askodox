package com.askodox.askodox

import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.exp
import kotlin.math.roundToInt
import kotlin.math.sin
import kotlin.math.sqrt

/**
 * Creator Camera noise filter, ASKODOX's own part (owner 2026-12-04: "noise cancellation kuda avaledu"). Pure maths, no
 * Android: runs on the phone after the phone's own noise suppressor, on 16-bit mono samples, in place.
 *
 * 1. A high-pass at [cutHz] takes away the low rumble of fans, vehicles and air coolers (a voice has almost nothing there).
 * 2. A soft gate learns the room's own noise level from the quiet moments ([floor]) and turns the sound DOWN (never to
 *    silence) while nobody speaks, so the hiss between words goes; a voice well above the floor passes untouched. The
 *    gain moves smoothly (fast up, slow down), so words are not cut and there are no clicks.
 *
 * Samples before the recording really starts are fed too (they only teach the noise level).
 */
class CleanVoice(private val rate: Int, private val cutHz: Double = 90.0) {
    private val b0: Double
    private val b1: Double
    private val b2: Double
    private val a1: Double
    private val a2: Double
    private var x1 = 0.0
    private var x2 = 0.0
    private var y1 = 0.0
    private var y2 = 0.0

    /** The room's noise level (RMS of the quiet moments). Starts at a quiet room's level, so speech from the very
     *  first moment is never taken for noise; it falls to the real level at the first pause. */
    var floor = START_FLOOR
        private set
    private var gain = 1.0
    private val up = 1.0 - exp(-1.0 / (0.005 * rate))
    private val down = 1.0 - exp(-1.0 / (0.15 * rate))
    private var work = DoubleArray(0)

    init {
        val w0 = 2.0 * PI * cutHz / rate
        val alpha = sin(w0) / (2.0 * 0.7071)
        val c = cos(w0)
        val a0 = 1.0 + alpha
        b0 = (1.0 + c) / 2.0 / a0
        b1 = -(1.0 + c) / a0
        b2 = (1.0 + c) / 2.0 / a0
        a1 = -2.0 * c / a0
        a2 = (1.0 - alpha) / a0
    }

    /** Cleans the first [count] samples of [samples] in place. */
    fun process(samples: ShortArray, count: Int = samples.size) {
        val n = count.coerceIn(0, samples.size)
        if (n == 0) return
        if (work.size < n) work = DoubleArray(n)
        var sum = 0.0
        for (i in 0 until n) {
            val x = samples[i].toDouble()
            val y = b0 * x + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
            x2 = x1
            x1 = x
            y2 = y1
            y1 = y
            work[i] = y
            sum += y * y
        }
        val rms = sqrt(sum / n)
        // Falls quickly to a quieter moment, rises very slowly (a voice never becomes "the noise").
        floor = when {
            rms < floor -> floor + (rms - floor) * 0.3
            else -> floor + (rms - floor) * 0.002
        }.coerceAtLeast(MIN_FLOOR)
        val target = gainFor(rms, floor)
        for (i in 0 until n) {
            gain += (target - gain) * (if (target > gain) up else down)
            samples[i] = (work[i] * gain).roundToInt().coerceIn(Short.MIN_VALUE.toInt(), Short.MAX_VALUE.toInt()).toShort()
        }
    }

    companion object {
        const val MIN_FLOOR = 20.0
        const val START_FLOOR = 150.0
        const val QUIET_GAIN = 0.15

        /** Gain for a 20 ms part: under 1.6x the room's noise = turned down, over 3.2x = untouched, a slope between. */
        fun gainFor(rms: Double, floor: Double): Double {
            if (floor <= 0.0) return 1.0
            val r = rms / floor
            return when {
                r >= 3.2 -> 1.0
                r <= 1.6 -> QUIET_GAIN
                else -> QUIET_GAIN + (r - 1.6) / 1.6 * (1.0 - QUIET_GAIN)
            }
        }
    }
}
