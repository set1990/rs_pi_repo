#include <iostream>
#include <cstdlib>
#include <chrono>
#include <csignal>
#include <atomic>
#include "async_logger.h"
#include "outer_connect.h"
#include "libipc.h"

std::atomic<bool> running{true};


msg_package create_msg()
{
	constexpr uint8_t RING = 6;
	constexpr uint8_t PIN_INPUT  = 25;
	constexpr uint8_t PIN_OTPUT0 = 12;
	constexpr uint8_t PIN_OTPUT1 = 23;
	constexpr uint8_t PIN_OTPUT2 = 24;
	msg_package ret;
	ret.type = msg_type::CONNECT;
	ret.payload[NUMBER_RING] = RING;
	ret.payload[NUMBER_PIN_INPUT] = PIN_INPUT;
	ret.payload[NUMBER_PIN_OTPUT0] = PIN_OTPUT0;
	ret.payload[NUMBER_PIN_OTPUT1] = PIN_OTPUT1;
	ret.payload[NUMBER_PIN_OTPUT2] = PIN_OTPUT2;
	return ret;
}

int main()
{
	std::signal(SIGINT,[](int){running.store(false, std::memory_order_relaxed); OuterConnect::requestStop(); IpcConnectorClient::clients_stop();});
	AsyncLogger::instance().load_config_ini("logger_server.ini");
	LOG_INFO("Start application");
	std::vector<std::thread> clientThreads;
	IpcConnectorClient ipc_connector;
	while(running)
	{
		OuterConnect client = OuterConnect::waitForConnectionRequest(8889);
		if(!client.check_socket()) continue;
		msg_package msg = create_msg();
		msg_package msg_ipc = ipc_connector.send_msg(msg);
		if(msg_ipc.type != msg_type::CONNECT) break;
		clientThreads.emplace_back([conn = std::move(client), &ipc_connector, msg, msg_ipc]() mutable {
			while(running)
			{
				LOG_INFO("Start client Thread");
				msg_ipc = ipc_connector.wait_for_msg();
				if(msg_ipc.type == msg_type::CALL_REQ)
				{
					LOG_DEBUG("Call run");
					conn.sendData(OuterConnect::RING_START);
					std::string msg_eth = conn.receiveData();
				    if(msg_eth == OuterConnect::ACCEPT)
				    {
				    	LOG_DEBUG("Call accept");
				    	msg.type = msg_type::REQ_ACCEPT;
				    	msg_ipc = ipc_connector.send_msg(msg);
				    	do
				    	{
					    	std::string msg_eth = conn.receiveData();
				    		if(msg_eth == OuterConnect::OPEN)
				    		{
				    			msg.type = msg_type::ACTION;
				    			LOG_DEBUG("Open door");
					    		msg_ipc = ipc_connector.send_msg(msg);
				    		}
				    		if(msg_eth == OuterConnect::END)
				    		{
				    			msg.type = msg_type::CALL_END;
				    			LOG_DEBUG("Finish call");
					    		msg_ipc = ipc_connector.send_msg(msg);
				    		}
				    	}
				    	while(msg.type !=msg_type::CALL_END);
				    }
				    else
				    {
				    	msg.type == msg_type::REQ_REJECT;
				    	msg_ipc = ipc_connector.send_msg(msg);
				    }
				}
			}
		});
	}

	for(auto& t : clientThreads)
	{
		if(t.joinable()) t.join();
	}

	LOG_INFO("Finish APP Good Bay!");
    return 0;
}
