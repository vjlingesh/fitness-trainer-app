package com.fitnesstrainer.droid.ai

import com.fitnesstrainer.droid.plan.Nutrients

/**
 * Turns a photo, a note and the day's context into a [MealEstimate].
 *
 * Pure: the caller hands it everything, including the prior estimate when this is a second pass.
 * Nothing here reaches for Room or the clock.
 */
object MealEstimator {
    /** Everything about the day that changes the answer. */
    data class Context(
        val targets: Nutrients,
        /** breakfast | lunch | dinner | snack — portion norms differ sharply by slot. */
        val slot: String,
        /** The planned meal this is standing in for, when there is one. */
        val plannedMeal: String = "",
        val eatenSoFar: Nutrients = Nutrients.ZERO,
        /**
         * The user's own prior estimates for similar meals, already corrected. Cheap context, and worth
         * more than a better prompt for anything eaten twice.
         */
        val priorMeals: List<String> = emptyList(),
    )

    /**
     * A second pass over a meal already estimated.
     *
     * The pair — what the model said, and what the user changed it to — is the whole correction
     * mechanism. Sending the original alongside the correction is what stops the model repeating
     * a mistake that was already pointed out.
     */
    data class Revision(
        val previous: MealEstimate,
        /** Numbers already fixed by hand, so the model works around them rather than over them. */
        val corrected: MealEstimate? = null,
        val addedDetail: String = "",
    )

    fun messages(
        note: String,
        images: List<ByteArray>,
        context: Context,
        revision: Revision? = null,
    ): List<OpenRouterClient.Message> {
        val prompt = buildString {
            append("Estimate the nutrition of this meal.\n\nMeal slot: ${context.slot}")
            if (context.plannedMeal.isNotEmpty()) {
                append(
                    "\nThe plan for this slot was: ${context.plannedMeal}. What was actually " +
                        "eaten may differ — go by the photo and the note.",
                )
            }
            append("\n\n\nThe person eating it:")
            append("\n- Daily targets: ${context.targets.macroSummary}.")
            append(
                "\n- Calcium target ${context.targets.calciumMg} mg — a micronutrient, not a macro.",
            )
            append("\n- Already eaten today: ${context.eatenSoFar.macroSummary}.")
            append(
                "\n- Goal is a body-recomposition, so protein and calcium matter more than " +
                    "precision on fat.",
            )

            if (context.priorMeals.isNotEmpty()) {
                append("\n\n\nTheir own earlier meals, already corrected by them — these are the ")
                append("best guide to their portion sizes:\n")
                append(context.priorMeals.joinToString("\n") { "- $it" })
            }
            if (note.isNotEmpty()) append("\n\nTheir note on this meal: $note")
            if (images.isEmpty()) {
                append(
                    "\n\nThere is no photo — work from the note alone, and say so in `uncertainty`.",
                )
            }

            if (revision != null) {
                append("\n\n\nThis is a re-estimate. You previously answered:\n")
                append(summarise(revision.previous))
                val corrected = revision.corrected
                if (corrected != null && corrected != revision.previous) {
                    append("\n\n\nThey corrected it to:\n")
                    append(summarise(corrected))
                    append(
                        "\nTreat their corrections as fact and keep them unless the new detail " +
                            "below contradicts them.",
                    )
                }
                if (revision.addedDetail.isNotEmpty()) {
                    append("\n\nNew detail they've added: ${revision.addedDetail}")
                }
            }
        }

        return listOf(
            OpenRouterClient.Message.system(SYSTEM_PROMPT),
            OpenRouterClient.Message.user(prompt, images = images),
        )
    }

    val SYSTEM_PROMPT =
        """
        You estimate the macronutrients of a meal from a photo and a written note, for one person
        who is tracking a body-recomposition diet.

        Rules:
        - Estimate what is on the plate, not a textbook serving. Judge portion from the photo
        against the plate, cutlery or hands visible in it.
        - The note overrides the photo where they disagree: it carries what a photo can't show —
        cooking oil, ghee, hidden sugar, whether the rice under the curry is a full cup.
        - Do not assume a cuisine from the dish name alone. Where the food IS South Asian
        home cooking, assume ghee or oil in the dals and sabzis unless told otherwise and don't
        under-count it — that fat is genuinely usually there and is the most commonly missed
        thing on the plate. Do not carry that assumption onto a grilled or baked plate, where
        it invents fat that was never added.
        - Say what you couldn't see in `uncertainty`, in one sentence. That sentence is what tells
        them what detail to add and ask again.
        - Fill `described` with what is on the plate, in one plain sentence, as if describing it
        to someone who can't see the photo. The photo is deleted as soon as you have answered and
        this sentence is all that survives it — it is what the estimate will be checked against
        months later, and what a second estimate will have to work from.
        - Set `confidence` honestly. `low` is the right answer for a dish whose portion or oil you
        are guessing at.
        - Numbers are whole numbers. Item kcal should roughly sum to the total.
        """.trimIndent()

    /** The shape the answer must take. */
    val SCHEMA = OpenRouterClient.ResponseSchema(
        name = "meal_estimate",
        schema = Json.objectSchema(
            mapOf(
                "items" to Json.arraySchema(
                    Json.objectSchema(
                        mapOf(
                            "name" to Json.type("string", "The dish or component, as eaten"),
                            "portion" to Json.type("string", "Estimated portion, e.g. '2 rotis'"),
                            "kcal" to Json.type("integer"),
                            "proteinG" to Json.type("integer"),
                        ),
                    ),
                    description = "Each component of the meal, separately",
                ),
                "kcal" to Json.type("integer"),
                "proteinG" to Json.type("integer"),
                "carbsG" to Json.type("integer"),
                "fatG" to Json.type("integer"),
                "calciumMg" to Json.type("integer"),
                "confidence" to Json.obj(
                    "type" to Json.str("string"),
                    "enum" to Json.arr(listOf(Json.str("low"), Json.str("medium"), Json.str("high"))),
                ),
                "uncertainty" to Json.type("string", "One sentence on what you couldn't tell"),
                "described" to Json.type(
                    "string",
                    "One sentence describing what is actually on the plate, as if to someone " +
                        "who can't see the photo. This is kept after the image is deleted.",
                ),
            ),
        ),
    )

    /**
     * One line per item plus the totals — how a prior estimate is fed back in, and how a past
     * meal is described to the model when it is used as an example.
     */
    fun summarise(estimate: MealEstimate): String {
        val items = estimate.items.joinToString("\n") {
            "  - ${it.name}, ${it.portion}: ${it.kcal} kcal, ${it.proteinG} g protein"
        }
        val totals = "${estimate.nutrients.macroSummary} (${estimate.calciumMg} mg calcium)"
        // The description leads: on a re-estimate the photo is long gone, and this sentence is
        // the only account of what was on the plate.
        return listOfNotNull(
            estimate.described.takeIf { it.isNotEmpty() }?.let { "  Seen: $it" },
            items.takeIf { it.isNotEmpty() },
            "  Totals: $totals",
        ).joinToString("\n")
    }
}
