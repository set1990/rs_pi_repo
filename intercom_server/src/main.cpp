#include <iostream>
#include <cstdlib>
#include <chrono>
#include <csignal>
#include <atomic>
#include "async_logger.h"
#include "outer_connect.h"
#include "libipc.h"

std::atomic<bool> running{true};

int main()
{
	std::cout << "stat11y" <<std::endl;
	std::signal(SIGINT,[](int){running.store(false, std::memory_order_relaxed);});
	AsyncLogger::instance().load_config_ini("logger_server.ini");
	LOG_INFO("Start application");
	std::vector<std::thread> clientThreads;
	while(running)
	{
		OuterConnect client = OuterConnect::waitForConnectionRequest(8889);
		if(!client.check_socket()) break;
		clientThreads.emplace_back([conn = std::move(client)]() mutable {
			while(true)
			{
				char val;
				std::cout<<"call start?: "<<std::endl;
				std::cin >> val;
				conn.sendData(OuterConnect::RING_START);
				std::string msg = conn.receiveData();
				if(msg == OuterConnect::ACCEPT)
				{
					std::cout<<"open?: "<<std::endl;
					std::cin >> val;
					conn.sendData(OuterConnect::OPEN);
					std::cout<<"end?: "<<std::endl;
					std::cin >> val;
					conn.sendData(OuterConnect::END);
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
