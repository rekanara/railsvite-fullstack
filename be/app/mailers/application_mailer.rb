# Branded transactional mail. The brand (name, logo, footer, contact) comes
# from the app settings at send time.
class ApplicationMailer < ActionMailer::Base
  self.delivery_job = MailDeliveryJob
  layout "mailer"
  helper_method :brand

  private

  def brand = @brand ||= AppSetting.current

  # Sends multipart text + branded HTML. `content` fills the HTML layout:
  # preheader, heading, paragraphs, button_text/button_url, code, note.
  def branded_mail(to:, subject:, text:, **content)
    @content = content
    @text = [ text, footer_text ].compact.join("\n\n")
    headers = { to:, subject:, from: email_address_with_name(Rails.configuration.app.smtp_from, brand.app_name) }
    headers[:reply_to] = brand.support_email if brand.support_email
    mail(headers) do |format|
      format.text { render plain: @text }
      format.html { render "layouts/branded" }
    end
  end

  def footer_text
    return brand.email_footer if brand.email_footer
    "Need help? Contact #{brand.support_email}." if brand.support_email
  end

  def web_link(path, token) = "#{Rails.configuration.app.web_url}#{path}?token=#{token}"
end
