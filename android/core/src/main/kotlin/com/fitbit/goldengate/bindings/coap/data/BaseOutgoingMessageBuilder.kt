// Copyright 2017-2020 Fitbit, Inc
// SPDX-License-Identifier: Apache-2.0

package com.fitbit.goldengate.bindings.coap.data

import io.reactivex.Observer
import io.reactivex.disposables.Disposable
import java.io.InputStream
import java.net.URI

/**
 * Progress observer for requests that set none. Unlike RxJava's EmptyComponent,
 * its onError ignores the error: EmptyComponent hands it to RxJavaPlugins, which
 * crashes the Golden Gate loop thread that reports CoAP errors.
 */
internal object IgnoringProgressObserver : Observer<Int> {
    override fun onSubscribe(d: Disposable) = d.dispose()
    override fun onNext(t: Int) = Unit
    override fun onError(e: Throwable) = Unit
    override fun onComplete() = Unit
}

/**
 * Base class for [MessageBuilder] providing common implementation
 */
abstract class BaseOutgoingMessageBuilder<T : Message> : OutgoingMessageBuilder<T> {

    internal val options = Options()
    internal var body: OutgoingBody = EmptyOutgoingBody()
    internal var progressObserver: Observer<Int> = IgnoringProgressObserver

    override fun option(option: Option): OutgoingMessageBuilder<T> {
        options.add(option)
        return this
    }

    override fun body(data: Data): OutgoingMessageBuilder<T> {
        body = BytesArrayOutgoingBody(data)
        return this
    }

    override fun body(stream: InputStream): OutgoingMessageBuilder<T> {
        body = InputStreamOutgoingBody(stream)
        return this
    }

    override fun body(fileUri: URI): OutgoingMessageBuilder<T> {
        body = FileUriOutgoingBody(fileUri)
        return this
    }

    override fun progressObserver(progressObserver: Observer<Int>): OutgoingMessageBuilder<T> {
        this.progressObserver = progressObserver
        return this
    }

    internal fun addAll(options: Options): OutgoingMessageBuilder<T> {
        this.options.addAll(options)
        return this
    }

}
