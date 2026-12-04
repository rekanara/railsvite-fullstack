require "net/smtp"

# deliver_later goes through this job: SMTP hiccups retry instead of losing a
# reset code or an invite. A retry may at worst send a mail twice.
class MailDeliveryJob < ActionMailer::MailDeliveryJob
  retry_on Net::OpenTimeout, Net::ReadTimeout, Errno::ECONNREFUSED, Errno::ECONNRESET, SocketError,
    Net::SMTPServerBusy, Net::SMTPUnknownError, wait: :polynomially_longer, attempts: 5
end
