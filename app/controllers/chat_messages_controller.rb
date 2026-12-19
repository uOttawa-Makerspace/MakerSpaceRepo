class ChatMessagesController < SessionsController
  before_action :signed_in

  def create
    order = JobOrder.not_deleted.find_by(id: chat_message_params[:job_order_id])
    return head :not_found unless order
    return head :forbidden unless can_access_order?(order)

    @chat_message = order.post_chat_message(chat_message_params[:message], current_user)

    refuse_message unless @chat_message.persisted?
  end

  def index
    @job_order = JobOrder.not_deleted.find(params[:job_order_id])
    return head :forbidden unless can_access_order?(@job_order)

    @chat_messages = @job_order.chat_messages.includes(:display_sender).order(created_at: :desc)

    render partial: 'chat_messages/message', collection: @chat_messages, as: :chat_message
  end

  private

  # A message that was not saved answers 422, so the chat keeps the typed text,
  # and shows why in the page's flash area.
  def refuse_message
    flash.now[:alert] = validation_message(@chat_message, "failed_saves.chat_message")
    render turbo_stream: turbo_stream.update("flash", partial: "layouts/flash"), status: :unprocessable_content
  end

  # Same audience as JobOrdersController#set_job_order: owner, staff or admin.
  def can_access_order?(order)
    order.accessible_by?(current_user)
  end

  def chat_message_params
    params.require(:chat_message).permit(:message, :job_order_id)
  end
end