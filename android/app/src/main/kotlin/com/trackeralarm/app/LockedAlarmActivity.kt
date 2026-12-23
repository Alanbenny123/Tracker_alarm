package com.trackeralarm.app

import android.app.Activity
import android.content.res.ColorStateList
import android.graphics.Color
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.graphics.drawable.RippleDrawable
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.view.WindowInsets
import android.view.WindowManager
import android.widget.Button
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import java.util.Locale

/**
 * Alarm controls only: saved places and the rest of the app stay behind keyguard.
 *
 * Used half-asleep or on a moving bus, so Stop and Snooze are large and sit in
 * easy reach of a thumb, and ending the trip, which cannot be undone, is kept
 * apart from them and needs a second tap.
 */
class LockedAlarmActivity : Activity() {
    private val handler = Handler(Looper.getMainLooper())
    private lateinit var reasonView: TextView
    private lateinit var nameView: TextView
    private lateinit var detailView: TextView
    private lateinit var endButton: Button
    private lateinit var content: LinearLayout

    /** The alarm whose End this trip button was tapped once, until it resets. */
    private var endArmedFor: String? = null
    private val resetEnd = Runnable { disarmEnd() }

    private val refresh = object : Runnable {
        override fun run() {
            val alarm = MultiAlarmRuntime.ringing(this@LockedAlarmActivity)
            if (alarm == null) { finish(); return }
            show(alarm)
            handler.postDelayed(this, 1000)
        }
    }

    private fun dp(value: Int): Int = (value * resources.displayMetrics.density + 0.5f).toInt()

    private fun show(alarm: MultiAlarmRuntime.Entry) {
        reasonView.text = when (alarm.triggerReason) {
            "time" -> "Time alarm"
            "both" -> "Time and distance alarm"
            else -> "Destination nearby"
        }
        nameView.text = alarm.displayName
        val waiting = MultiAlarmRuntime.live(this).count { it.status == "triggered" && it.id != alarm.id }
        val parts = listOfNotNull(
            if (alarm.triggerReason != "time") "Within ${distance(alarm.radius)}" else null,
            if (waiting > 0) "$waiting more alert${if (waiting == 1) "" else "s"} waiting" else null,
        )
        detailView.text = parts.joinToString(" · ")
        detailView.visibility = if (parts.isEmpty()) View.GONE else View.VISIBLE
        // A second alarm may have taken over the screen; its trip was not tapped.
        if (endArmedFor != null && endArmedFor != alarm.id) disarmEnd()
    }

    private fun distance(metres: Float): String =
        if (metres >= 1000f) String.format(Locale.US, "%.1f km", metres / 1000f).replace(".0 km", " km")
        else "${metres.toInt()} m"

    private fun label(text: String, sizeSp: Float, color: Int, bold: Boolean, tag: String) =
        TextView(this).apply {
            this.tag = tag
            this.text = text
            setTextSize(TypedValue.COMPLEX_UNIT_SP, sizeSp)
            setTextColor(color)
            if (bold) typeface = Typeface.DEFAULT_BOLD
        }

    private fun roundedButton(
        text: String, tag: String, heightDp: Int, sizeSp: Float, bold: Boolean,
        fill: Int, stroke: Int, strokeDp: Int, textColor: Int,
    ) = Button(this).apply {
        this.tag = tag
        this.text = text
        // setAllCaps needs Android 9; clearing the transformation works on every version.
        transformationMethod = null
        stateListAnimator = null
        minHeight = 0
        minimumHeight = 0
        gravity = Gravity.CENTER
        setPadding(dp(16), 0, dp(16), 0)
        setTextSize(TypedValue.COMPLEX_UNIT_SP, sizeSp)
        setTextColor(textColor)
        if (bold) typeface = Typeface.DEFAULT_BOLD
        layoutParams = LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, dp(heightDp))
        setButtonLook(this, fill, stroke, strokeDp, textColor)
    }

    private fun setButtonLook(button: Button, fill: Int, stroke: Int, strokeDp: Int, textColor: Int) {
        val shape = GradientDrawable().apply {
            cornerRadius = dp(16).toFloat()
            setColor(fill)
            if (strokeDp > 0) setStroke(dp(strokeDp), stroke)
        }
        val ripple = if (Color.alpha(fill) == 0 || Color.red(fill) < 128) 0x33FFFFFF else 0x33000000
        button.background = RippleDrawable(ColorStateList.valueOf(ripple), shape, null)
        button.setTextColor(textColor)
    }

    private fun armEnd(alarmId: String) {
        endArmedFor = alarmId
        endButton.text = "Tap again to end trip"
        setButtonLook(endButton, ARMED_FILL, ARMED_STROKE, 2, ARMED_TEXT)
        endButton.announceForAccessibility("Tap again to end trip")
        handler.removeCallbacks(resetEnd)
        handler.postDelayed(resetEnd, END_CONFIRM_MS)
    }

    private fun disarmEnd() {
        endArmedFor = null
        handler.removeCallbacks(resetEnd)
        if (!::endButton.isInitialized) return
        endButton.text = "End this trip"
        setButtonLook(endButton, Color.TRANSPARENT, IDLE_END_STROKE, 1, IDLE_END_TEXT)
    }

    @Suppress("DEPRECATION")
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (MultiAlarmRuntime.ringing(this) == null) { finish(); return }
        if (Build.VERSION.SDK_INT >= 27) {
            setShowWhenLocked(true)
            setTurnScreenOn(true)
        } else window.addFlags(WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED or WindowManager.LayoutParams.FLAG_TURN_SCREEN_ON)

        content = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(24), dp(24), dp(24), dp(16))
            setBackgroundColor(Color.BLACK)
        }
        reasonView = label("", 15f, MUTED, false, "reason")
        nameView = label("", 30f, Color.WHITE, true, "name").apply { setPadding(0, dp(6), 0, 0) }
        detailView = label("", 16f, MUTED, false, "detail").apply { setPadding(0, dp(10), 0, 0) }
        content.addView(reasonView)
        content.addView(nameView)
        content.addView(detailView)
        // Pushes the controls down to where a thumb rests.
        content.addView(View(this), LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f))

        fun act(action: (String) -> Unit) = View.OnClickListener {
            MultiAlarmRuntime.ringing(this)?.let { action(it.id) }
            handler.removeCallbacks(refresh)
            refresh.run()
        }

        content.addView(roundedButton("Stop this alert", "stop", 72, 20f, true,
            Color.WHITE, Color.WHITE, 0, Color.BLACK).apply {
            setOnClickListener(act { MultiAlarmRuntime.dismiss(this@LockedAlarmActivity, it) })
        })
        content.addView(roundedButton("Snooze 1 minute", "snooze", 60, 18f, false,
            Color.TRANSPARENT, Color.WHITE, 2, Color.WHITE).apply {
            (layoutParams as LinearLayout.LayoutParams).topMargin = dp(14)
            setOnClickListener(act { MultiAlarmRuntime.snooze(this@LockedAlarmActivity, it, 1) })
        })
        endButton = roundedButton("End this trip", "end", 52, 16f, false,
            Color.TRANSPARENT, IDLE_END_STROKE, 1, IDLE_END_TEXT).apply {
            // Well apart from Stop and Snooze so a thumb aimed at them cannot land here.
            (layoutParams as LinearLayout.LayoutParams).topMargin = dp(44)
            setOnClickListener {
                val alarm = MultiAlarmRuntime.ringing(this@LockedAlarmActivity) ?: return@setOnClickListener
                if (endArmedFor != alarm.id) {
                    armEnd(alarm.id)
                } else {
                    disarmEnd()
                    MultiAlarmRuntime.finish(this@LockedAlarmActivity, alarm.id, "completed")
                    // Not `handler`: inside a Button that means the button's own handler.
                    this@LockedAlarmActivity.handler.removeCallbacks(refresh)
                    refresh.run()
                }
            }
        }
        content.addView(endButton)

        val scroll = ScrollView(this).apply {
            setBackgroundColor(Color.BLACK)
            // Short content still fills the screen, so the controls reach the bottom.
            isFillViewport = true
            addView(content, ViewGroup.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT))
        }
        // From Android 15 the window draws under the status and navigation bars.
        scroll.setOnApplyWindowInsetsListener { _, insets ->
            val bars = systemBarInsets(insets)
            content.setPadding(dp(24) + bars[0], dp(24) + bars[1], dp(24) + bars[2], dp(16) + bars[3])
            insets
        }
        setContentView(scroll)
        scroll.requestApplyInsets()
        MultiAlarmRuntime.setPlaybackResumeRequired(this, false)
        MultiAlarmRuntime.refresh(this)
    }

    /** Left, top, right and bottom space taken by system bars and any camera cut-out. */
    @Suppress("DEPRECATION")
    private fun systemBarInsets(insets: WindowInsets): IntArray =
        if (Build.VERSION.SDK_INT >= 30) {
            val bars = insets.getInsets(WindowInsets.Type.systemBars() or WindowInsets.Type.displayCutout())
            intArrayOf(bars.left, bars.top, bars.right, bars.bottom)
        } else {
            intArrayOf(insets.systemWindowInsetLeft, insets.systemWindowInsetTop,
                insets.systemWindowInsetRight, insets.systemWindowInsetBottom)
        }

    override fun onResume() {
        super.onResume()
        if (::nameView.isInitialized) refresh.run()
    }

    override fun onPause() {
        handler.removeCallbacks(refresh)
        disarmEnd()
        super.onPause()
    }

    private companion object {
        const val END_CONFIRM_MS = 4_000L
        val MUTED = Color.parseColor("#A8A8A8")
        val IDLE_END_STROKE = Color.parseColor("#6B3A38")
        val IDLE_END_TEXT = Color.parseColor("#FF9A92")
        val ARMED_FILL = Color.parseColor("#4A1614")
        val ARMED_STROKE = Color.parseColor("#FF6B62")
        val ARMED_TEXT = Color.parseColor("#FFD2CE")
    }
}
