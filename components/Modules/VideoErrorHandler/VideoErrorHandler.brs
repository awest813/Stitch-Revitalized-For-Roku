' VideoErrorHandler.brs - Handles error recovery and retry logic for video playback

sub init()
    m.maxRetries = 3
    m.retryDelay = 2000 ' 2 seconds initial delay
    m.maxRetryDelay = 30000 ' 30 seconds max delay
    m.currentRetryCount = 0
    m.lastErrorTime = 0
    m.errorHistory = []

    ' Error recovery strategies
    m.recoveryStrategies = {
        "connection_error": "retry_with_backoff",
        "buffer_timeout": "quality_downgrade",
        "stream_unavailable": "quality_downgrade",
        "stream_not_found": "fail_immediately",
        "authentication_error": "retry_with_backoff",
        "excessive_buffering": "quality_downgrade",
        "stream_format_error": "quality_downgrade",
        "media_decode_error": "quality_downgrade",
        "server_error": "retry_with_backoff",
        "codec_incompatible": "fail_immediately"
    }
end sub

function handleVideoError(errorCode as integer, errorMessage as string, video as object, contentRequested as object) as object
    ' Log error to history
    m.errorHistory.push({
        code: errorCode,
        message: errorMessage,
        timestamp: CreateObject("roDateTime").AsSeconds()
    })

    ' Determine error type and recovery strategy
    errorType = classifyError(errorCode, errorMessage)
    strategy = m.recoveryStrategies[errorType]

    ' ? "[VideoErrorHandler] Error detected - Code: "; errorCode; ", Type: "; errorType; ", Strategy: "; strategy

    recovery = {
        shouldRetry: false,
        action: "fail",
        delay: 0,
        newContent: invalid
    }

    if strategy = "quality_downgrade"
        newQuality = getNextLowerQuality(video)
        if newQuality <> invalid
            recovery.shouldRetry = true
            recovery.action = "change_quality"
            recovery.newContent = newQuality
            return recovery
        end if
        ' Nothing lower to switch to — fall through to a plain retry
    end if

    ' Every plain retry counts against maxRetries, so a persistent error always
    ' ends in "fail" and the user gets a message instead of an endless loop.
    if strategy <> "fail_immediately" and m.currentRetryCount < m.maxRetries
        m.currentRetryCount = m.currentRetryCount + 1
        recovery.shouldRetry = true
        recovery.action = "retry"
        recovery.delay = calculateBackoffDelay()
    end if

    return recovery
end function

function classifyError(errorCode as integer, errorMessage as string) as string
    if errorMessage.InStr("970") > -1 or errorMessage.InStr("buffer:loop:demux") > -1
        return "codec_incompatible"
    else if errorCode = 9
        if errorMessage.InStr("all bitrates") > -1
            return "stream_format_error"
        else
            return "media_decode_error"
        end if
    else if errorCode >= -5 and errorCode <= -1
        if errorCode = -5 and (errorMessage.InStr("demux") > -1 or errorMessage.InStr("970") > -1)
            return "codec_incompatible"
        else
            return "connection_error"
        end if
    else if errorCode >= 400 and errorCode <= 499
        if errorCode = 401 or errorCode = 403
            return "authentication_error"
        else if errorCode = 404
            return "stream_not_found"
        else
            return "stream_unavailable"
        end if
    else if errorCode >= 500 and errorCode <= 599
        return "server_error"
    else if errorMessage.InStr("buffer") > -1 or errorMessage.InStr("timeout") > -1
        return "buffer_timeout"
    else if errorMessage.InStr("excessive") > -1 or errorMessage.InStr("stall") > -1
        return "excessive_buffering"
    else
        return "connection_error"
    end if
end function

function calculateBackoffDelay() as integer
    ' Exponential backoff with jitter
    baseDelay = m.retryDelay * (2 ^ (m.currentRetryCount - 1))
    jitter = Rnd(500) ' Add random jitter up to 500ms
    delay = baseDelay + jitter

    if delay > m.maxRetryDelay
        delay = m.maxRetryDelay
    end if

    return delay
end function

' Returns { qualityID, qualityIndex } of the next lower quality, or invalid when
' there is none. qualityOptions is ordered: "Automatic", then highest to lowest.
function getNextLowerQuality(video as object) as object
    options = video.qualityOptions
    if options = invalid then return invalid

    currentIndex = 0
    for i = 0 to options.count() - 1
        if options[i] = video.selectedQuality
            currentIndex = i
            exit for
        end if
    end for

    nextIndex = currentIndex + 1
    if currentIndex = 0
        ' On Automatic, index 1 is the highest quality — start mid-range instead
        nextIndex = Int(options.count() / 2)
        if nextIndex < 2 then return invalid
    end if
    if nextIndex >= options.count() then return invalid

    return {
        qualityID: options[nextIndex],
        qualityIndex: nextIndex
    }
end function

sub resetErrorState()
    m.currentRetryCount = 0
    m.errorHistory = []
    ' ? "[VideoErrorHandler] Error state reset"
end sub

function getErrorStatistics() as object
    stats = {
        totalErrors: m.errorHistory.count(),
        retryCount: m.currentRetryCount,
        errorTypes: {}
    }

    for each error in m.errorHistory
        errorType = classifyError(error.code, error.message)
        if stats.errorTypes[errorType] = invalid
            stats.errorTypes[errorType] = 0
        end if
        stats.errorTypes[errorType] = stats.errorTypes[errorType] + 1
    end for

    return stats
end function

function getUserFriendlyErrorMessage(errorCode as integer, errorType as string) as object
    messages = {
        "connection_error": {
            title: "Connection Problem",
            message: "Unable to connect to the stream. Please check your internet connection and try again.",
            suggestion: "Check your network connection"
        },
        "buffer_timeout": {
            title: "Stream Loading Issue",
            message: "The stream is taking too long to load. This may be due to network congestion.",
            suggestion: "Try selecting a lower video quality"
        },
        "stream_unavailable": {
            title: "Stream Unavailable",
            message: "This stream is temporarily unavailable. The broadcaster may have ended the stream.",
            suggestion: "Try refreshing or check back later"
        },
        "stream_not_found": {
            title: "Stream Not Found",
            message: "This stream could not be found. It may have been deleted or moved.",
            suggestion: "Return to browse for other streams"
        },
        "authentication_error": {
            title: "Authentication Required",
            message: "You need to sign in again to access this content.",
            suggestion: "Please sign in to continue"
        },
        "excessive_buffering": {
            title: "Playback Issue",
            message: "The stream is experiencing frequent interruptions.",
            suggestion: "Try lowering the video quality or check your connection speed"
        },
        "stream_format_error": {
            title: "Stream Format Error",
            message: "Unable to play this stream format. The stream may be using an incompatible encoding.",
            suggestion: "Try a different quality setting or contact support"
        },
        "media_decode_error": {
            title: "Playback Error",
            message: "There was a problem playing the video stream.",
            suggestion: "Try selecting a different video quality"
        },
        "server_error": {
            title: "Service Issue",
            message: "The streaming service is experiencing problems. Please try again later.",
            suggestion: "Wait a moment and try again"
        },
        "codec_incompatible": {
            title: "Video Format Not Supported",
            message: "This video cannot be played on your Roku device due to codec or resolution incompatibility.",
            suggestion: "Try selecting a lower quality setting (720p or below) from the stream options"
        }
    }

    ' Default message if error type not found
    if messages[errorType] = invalid
        return {
            title: "Playback Error",
            message: "Unable to play this stream. Error code: " + errorCode.toStr(),
            suggestion: "Please try again later"
        }
    end if

    return messages[errorType]
end function
