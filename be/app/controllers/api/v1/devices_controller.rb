module Api
  module V1
    # Push registration for the caller's devices.
    class DevicesController < ApplicationController
      def create
        input = validated(deviceId: { required: true, length: 1..191 }, token: { required: true, length: 1..1024 },
                          device: { type: :hash })
        Device.register!(current_user, device_id: input[:deviceId], token: input[:token], info: input[:device] || {})
        head :no_content
      end

      def destroy
        current_user.devices.where(device_id: params[:device_id]).delete_all
        head :no_content
      end
    end
  end
end
