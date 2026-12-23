package com.murmur.app

import android.app.Activity
import android.app.AlertDialog
import android.content.Intent
import android.net.Uri
import android.text.InputType
import android.view.View
import android.view.WindowManager
import android.widget.Button
import android.widget.EditText
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import android.widget.Toast

/** Hugging Face gates Gemma by account. The read token never enters Flutter or storage. */
internal fun requestGemmaAccess(activity: Activity, complete: (String?) -> Unit): AlertDialog {
    val padding = (activity.resources.displayMetrics.density * 20).toInt()
    val form = LinearLayout(activity).apply {
        orientation = LinearLayout.VERTICAL
        setPadding(padding, padding / 2, padding, 0)
    }
    fun link(label: String, url: String) {
        form.addView(Button(activity, null, android.R.attr.borderlessButtonStyle).apply {
            text = label
            isAllCaps = false
            setOnClickListener {
                try {
                    activity.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url)))
                } catch (_: android.content.ActivityNotFoundException) {
                    Toast.makeText(activity, "Open Hugging Face in a browser to continue.", Toast.LENGTH_LONG).show()
                }
            }
        })
    }
    form.addView(TextView(activity).apply {
        text = "Sign in to Hugging Face and accept the Gemma terms. Use a read token with access to this model. Murmur uses it only for this download and does not save it."
    })
    link("Review Gemma terms", ModelDownload.GEMMA_PAGE)
    link("Get a Hugging Face read token", "https://huggingface.co/settings/tokens")
    val input = EditText(activity).apply {
        hint = "Hugging Face read token"
        inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_PASSWORD
        isSingleLine = true
        isSaveEnabled = false
        importantForAutofill = View.IMPORTANT_FOR_AUTOFILL_NO_EXCLUDE_DESCENDANTS
        imeOptions = android.view.inputmethod.EditorInfo.IME_FLAG_NO_PERSONALIZED_LEARNING
    }
    form.addView(input)
    val dialog = AlertDialog.Builder(activity)
        .setTitle("Download Gemma 3 1B")
        .setView(ScrollView(activity).apply { addView(form) })
        .setPositiveButton("Download", null)
        .setNegativeButton("Cancel", null)
        .create()
    dialog.window?.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
    var accepted = false
    dialog.setOnDismissListener {
        input.text.clear()
        if (!accepted) complete(null)
    }
    dialog.show()
    dialog.getButton(AlertDialog.BUTTON_POSITIVE).setOnClickListener {
        val value = input.text.toString().trim()
        if (!value.matches(Regex("hf_[A-Za-z0-9]+"))) {
            input.error = "Enter a Hugging Face read token."
        } else {
            accepted = true
            input.text.clear()
            dialog.dismiss()
            complete(value)
        }
    }
    return dialog
}
