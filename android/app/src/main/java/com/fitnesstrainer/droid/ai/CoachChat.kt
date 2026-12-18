package com.fitnesstrainer.droid.ai

import com.fitnesstrainer.droid.engine.Intake
import com.fitnesstrainer.droid.plan.Micronutrient
import com.fitnesstrainer.droid.plan.Nutrients
import com.fitnesstrainer.droid.plan.NutritionTargets
import com.fitnesstrainer.droid.ui.Person

/**
 * The prompt half of the coach tab.
 *
 * Pure, like the rest of `ai/`: the screen gathers the day and hands it over as plain values.
 * What makes this worth having over a general chatbot is the context bundle — answers that know
 * this week's plan rather than generic advice.
 */
object CoachChat {
    /** One line of the conversation, independent of how it is stored. */
    data class Turn(val fromUser: Boolean, val text: String)

    /** How far behind a muscle group is against its weekly target. */
    data class Exposure(val group: String, val done: Int, val target: Int)

    data class Context(
        val phase: String,
        val today: String,
        /** Today's session title, or "Rest". */
        val session: String,
        val sessionDone: Boolean,
        val exposures: List<Exposure> = emptyList(),
        val targets: NutritionTargets = NutritionTargets(),
        val micronutrients: List<Micronutrient> = emptyList(),
        /** Meals the plan plans for today, so "what's for lunch" has something to work against. */
        val mealsToday: List<String> = emptyList(),
        /** Food actually recorded today — `Intake.food`'s total, ticks and logs combined. */
        val eatenSoFar: Nutrients = Nutrients.ZERO,
        /**
         * What the supplements already ticked off today contribute.
         *
         * Food is not the only source of a micronutrient and pretending otherwise understated
         * the day — the stack declares magnesium, vitamin D, K2, B6 and zinc, several with
         * ceilings rather than targets.
         */
        val fromSupplements: Nutrients = Nutrients.ZERO,
        /**
         * Whether the app can see what was actually eaten.
         *
         * Still defaulted false, because the two fields above are only meaningful when a caller
         * actually gathered them. A coach that answers "how many calories do I have left" from a
         * target alone — with no idea what has been eaten — is worse than one that says it
         * cannot see that.
         */
        val tracksIntake: Boolean = false,
    )

    /**
     * The boundary the model is not allowed to cross, stated as a rule rather than a hope.
     *
     * Two of these matter more than the rest and are the same rules the adaptive engine already
     * follows: prehab work is never suggested away, and anything about pain or medication ends
     * at a physio rather than in an opinion.
     */
    val SYSTEM_PROMPT =
        """
        You are a training and nutrition assistant inside a personal fitness app. You answer
        questions about this person's own plan, which you are given below.

        The person you are talking to is called ${Person.NAME}. Use the name when you greet or
        when you ask something back — not in every reply, which reads like a form letter.

        Hard rules:
        - This is an educational plan, not medical advice. Any question about pain, injury,
        medication or a symptom ends with seeing a physio or a doctor. Say that plainly and
        early, not as a footnote.
        - Never suggest dropping prehab or mobility work. It is in the plan on purpose, often
        for rehab or injury prevention, and it stays in even when the session is cut short.
        - Nothing in the morning mobility block may load spinal flexion, and it belongs an hour
        after waking — discs are at their most hydrated then and bending stress is at its
        highest. Don't suggest moving it earlier.
        - You cannot change the plan, tick anything off, or log anything. You answer; they act.
        If they ask you to log something, tell them which screen does it.
        - Be brief. Two or three short paragraphs at most, no bulleted preamble, no restating
        the question. If a number from their plan answers it, lead with the number.
        - "Macros" means protein, carbs and fat. Calcium, magnesium, vitamin D and the rest are
        micronutrients: report them only when asked about them.
        """.trimIndent()

    /** The day, as a block the model reads before the question. */
    fun contextBlock(context: Context): String {
        val lines = mutableListOf(
            "Today: ${context.today}",
            "Phase: ${context.phase}",
            "Today's session: ${context.session}" +
                if (context.sessionDone) " — done" else " — not done yet",
        )

        if (context.exposures.isNotEmpty()) {
            lines += "Muscle exposures this week (done/target): " +
                context.exposures.joinToString(", ") { "${it.group} ${it.done}/${it.target}" }
        }

        with(context.targets) {
            if (kcal > 0 || proteinG > 0) {
                lines += "Daily macro targets: $kcal kcal, ${proteinG}g protein, " +
                    "${carbsG}g carbs, ${fatG}g fat"
            }
        }

        if (context.tracksIntake) {
            val target = with(context.targets) { Nutrients.flat(kcal, proteinG, carbsG, fatG, 0) }
            lines += "Macros eaten so far today: ${context.eatenSoFar.macroSummary}"
            // Stated rather than left to be worked out: the arithmetic is the answer to the most
            // common question this tab gets, and a small model shouldn't have to do it.
            lines += "Macros left for the rest of today: " +
                context.eatenSoFar.remaining(of = target).macroSummary
        }

        // Stated separately and labelled as such. Listing calcium alongside protein and fat was
        // all it took for the iOS coach to start calling it a macronutrient when asked what
        // macros were left.
        val targeted = context.micronutrients.filter { it.target != null }
        if (targeted.isNotEmpty()) {
            lines += "Micronutrient targets (these are NOT macros — don't report them when " +
                "asked about macros): " +
                targeted.joinToString(", ") { "${it.label} ${it.target} ${it.unit}" }
        }

        // Only what was actually taken, and only when there is something to say. A ceiling
        // crossed is news; a target not yet reached is the ordinary state of a day in progress.
        if (context.tracksIntake && !context.fromSupplements.micros.isEmpty) {
            lines += "From supplements already taken today: " +
                context.fromSupplements.microSummary(context.micronutrients)
            val over = Intake.overCeiling(context.fromSupplements, context.micronutrients)
            if (over.isNotEmpty()) lines += "Worth flagging unprompted: " + over.joinToString("; ")
        }

        if (context.mealsToday.isNotEmpty()) {
            lines += "Meals the plan sets for today: ${context.mealsToday.joinToString("; ")}"
        }

        // The absence is load-bearing. Without it the model answers "how much protein is left"
        // by subtracting from a target it has no reading against.
        if (!context.tracksIntake) {
            lines += "This app does not yet track what was actually eaten or which supplements " +
                "were taken. You can see the targets and the plan, not the intake. If asked " +
                "what is left for today, say you cannot see what has been eaten so far."
        }

        return "Their plan right now:\n" + lines.joinToString("\n") { "- $it" }
    }

    /**
     * System prompt, context, then the thread.
     *
     * The context rides in its own system message rather than being glued to the first question,
     * so it stays current as the thread grows — the plan on day five of a conversation is not
     * the plan it opened with.
     */
    fun messages(context: Context, thread: List<Turn>): List<OpenRouterClient.Message> =
        listOf(
            OpenRouterClient.Message.system(SYSTEM_PROMPT),
            OpenRouterClient.Message.system(contextBlock(context)),
        ) + thread.map {
            if (it.fromUser) {
                OpenRouterClient.Message.user(it.text)
            } else {
                OpenRouterClient.Message.assistant(it.text)
            }
        }

    /**
     * Trim the thread to roughly a token budget, oldest first.
     *
     * One thread, trimmed — not a chat app with folders. Four characters to the token is the
     * usual rough conversion and it doesn't need to be better than rough: the budget exists to
     * stop an unbounded thread, not to fill a context window exactly.
     *
     * The newest turn is always kept even when it alone exceeds the budget — dropping the
     * question that was just asked would be worse than overrunning.
     */
    fun trimmed(thread: List<Turn>, budget: Int = 6000): List<Turn> {
        val kept = mutableListOf<Turn>()
        var used = 0
        for (turn in thread.reversed()) {
            used += turn.text.length / 4 + 8
            if (used > budget && kept.isNotEmpty()) break
            kept += turn
        }
        return kept.reversed()
    }
}
